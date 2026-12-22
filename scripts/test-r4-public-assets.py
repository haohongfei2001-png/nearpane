#!/usr/bin/env python3
"""Offline tests of the two R4 tags; no signing, keychain, or network."""
import copy
import hashlib
import importlib
import io
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import urllib.error
from unittest.mock import Mock, patch

import r4_public_assets as distribution
with patch.dict(os.environ, {"NEARPANE_PUBLIC_PRESET": "spaces-r4"}):
    release = importlib.import_module("public-release")


class Body(io.BytesIO):
    status = 200

    def __init__(self, data, url):
        super().__init__(data)
        self.url = url


class R4Assets(unittest.TestCase):
    source = "7" * 40

    def legacy(self):
        tag, prefix = "nearpane-v0.0.3", "Nearpane-0.0.3-118-arm64"
        base = distribution.WEB + "/releases/download/" + tag + "/"
        website = dict(schemaVersion=1, product="Nearpane", status="READY_FOR_PUBLIC_READBACK", architecture="arm64",
                       version="0.0.3", build=118, sourceCommit=self.source,
                       releaseURL=distribution.WEB + "/releases/tag/" + tag,
                       download=dict(url=base + prefix + ".dmg", bytes=512, sha256="2" * 64))
        feed = ('<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>'
                '<sparkle:version>118</sparkle:version><sparkle:shortVersionString>0.0.3</sparkle:shortVersionString>'
                f'<enclosure url="{base}{prefix}.zip" length="256"/></item></channel></rss>').encode()
        meta = dict(tag_name=tag, target_commitish=self.source, id=18, draft=False, prerelease=False,
                    published_at="2026-12-05T09:12:33Z", html_url=website["releaseURL"], assets=[
                        dict(id=i + 10, name=prefix + suffix, state="uploaded", size=size,
                             digest="sha256:" + digest, browser_download_url=base + prefix + suffix)
                        for i, (suffix, size, digest) in enumerate(((".dmg", 512, "2" * 64), (".zip", 256, "3" * 64)))])
        return website, feed, meta

    def read_legacy(self, website, feed, meta, *, tag_source=None, public_feed=None, public_size="512", rate_limited=False,
                    publication=False):
        tools = release.release_versions
        def resolve(root, pending):
            self.assertEqual(pending, [])
            files = {"website/release.json": json.dumps(website).encode(), "website/updates/nearpane/appcast.xml": feed,
                     "Resources/Info.plist": plistlib.dumps(dict(CFBundleIdentifier="com.holdsnow.nearpane.host",
                         CFBundleExecutable="NearpaneHost", CFBundleVersion="118", CFBundleShortVersionString="0.0.3"))}
            return {"refs/heads/main": "1" * 40}, lambda sha, path: files[path]
        def fetch(url):
            if url.endswith("appcast.xml"):
                return Body(feed if public_feed is None else public_feed, url)
            response = Body(b"", url)
            response.headers = {"Content-Length": public_size}
            response.read = Mock(side_effect=AssertionError("Do not redownload the full predecessor for each inventory"))
            return response
        limited = urllib.error.HTTPError(distribution.API + "/releases/latest", 403, "rate limit", {}, None)
        ref = ((tag_source or self.source) + "\trefs/tags/nearpane-v0.0.3\n").encode()
        fallback = subprocess.CompletedProcess([], 0, json.dumps(meta).encode(), b"")
        with patch.object(tools, "tracks", return_value=[]), patch.object(distribution, "github", return_value=meta,
                side_effect=limited if rate_limited else None), patch.object(distribution, "open_public", side_effect=fetch), \
                patch.object(tools.subprocess, "check_output", return_value=ref), \
                patch.object(tools.subprocess, "run", return_value=fallback) as gh:
            result = (tools.published_predecessor(release.ROOT, website, feed) if publication else
                      tools.freeze_inventory(release.ROOT, ("0.1.0", 119), resolve))
            if rate_limited:
                self.assertEqual(gh.call_args.args[0], ["gh", "api", "--hostname", "github.com",
                                                       "repos/" + distribution.REPO + "/releases/latest"])
            else:
                gh.assert_not_called()
            return result

    def test_ready_predecessor_uses_publication_and_still_requires_the_latest_signed_donor_pin(self):
        website, feed, meta = self.legacy()
        result = self.read_legacy(website, feed, meta)
        tools = release.release_versions
        tools.validate_inventory(result, ("0.1.0", 119), [])
        pin = dict(version="0.0.3", build=118, sourceRevision=self.source)
        tools.verify_predecessor(result, pin)
        for wrong in (None, dict(pin, sourceRevision="8" * 40), dict(version="0.0.2", build=107)):
            with self.subTest(pin=wrong), self.assertRaises(ValueError):
                tools.verify_predecessor(result, wrong)
        self.assertEqual(website["status"], "READY_FOR_PUBLIC_READBACK")

    def test_ready_predecessor_rejects_unpublished_changed_assets_tags_and_public_feed(self):
        website, feed, meta = self.legacy()
        for mutate in (lambda m: m.update(draft=True), lambda m: m.update(prerelease=True),
                       lambda m: m.update(tag_name="nearpane-v0.0.4"), lambda m: m.update(target_commitish="8" * 40),
                       lambda m: m["assets"][0].update(digest="sha256:" + "9" * 64),
                       lambda m: m["assets"][0].update(size=513), lambda m: m["assets"][0].update(state="new"),
                       lambda m: m["assets"][1].update(browser_download_url="https://example.com/update.zip")):
            changed = copy.deepcopy(meta)
            mutate(changed)
            with self.subTest(metadata=changed), self.assertRaises(ValueError):
                self.read_legacy(website, feed, changed)
        for options in (dict(tag_source="8" * 40), dict(public_feed=feed + b"changed"), dict(public_size="513")):
            with self.subTest(options=options), self.assertRaises(ValueError):
                self.read_legacy(website, feed, meta, **options)
        with self.assertRaises(ValueError):
            self.read_legacy(website, feed.replace(b"118-arm64.zip", b"117-arm64.zip"), meta)

    def test_ready_predecessor_rate_limit_fallback_keeps_public_release_checks(self):
        website, feed, meta = self.legacy()
        self.read_legacy(website, feed, meta, rate_limited=True)
        with self.assertRaises(ValueError):
            self.read_legacy(website, feed, dict(meta, draft=True), rate_limited=True)

    def test_publication_returns_only_verified_original_assets_for_private_baseline(self):
        website, feed, meta = self.legacy()
        meta["assets"].append({"name": "unrelated-public-note.txt"})
        result = self.read_legacy(website, feed, meta, publication=True)
        self.assertEqual((result["version"], result["build"], result["sourceRevision"]), ("0.0.3", 118, self.source))
        self.assertEqual(result["feedSHA256"], hashlib.sha256(feed).hexdigest())
        self.assertEqual(result["assets"]["Nearpane-0.0.3-118-arm64.zip"], dict(
            sha256="3"*64, byteCount=256, url=meta["assets"][1]["browser_download_url"]))
        self.assertEqual(len(result["assets"]), 2)

    def fixture(self, module=True):
        tag = release.MODULE_TAG if module else release.TAG
        prefix = f"Nearpane-{release.VERSION}-{release.BUILD}-"
        names = [prefix + slug + ".zip" for slug, *_ in release.MODULES] + [release.R4_SIDECAR] if module else [
            prefix + "arm64.zip", prefix + "arm64.dmg"]
        expected = {n: {"sha256":hashlib.sha256(n.encode()).hexdigest(), "byteCount":len(n)} for n in names}
        meta = {"tag_name":tag, "target_commitish": self.source, "id":18, "draft":False,
                "prerelease":module, "published_at":"2026-11-29T12:00:00Z", "html_url":distribution.WEB+"/releases/tag/"+tag,
                "assets":[{"id":i+10,"name":n,"state":"uploaded","size":expected[n]["byteCount"],
                           "digest":"sha256:"+expected[n]["sha256"],
                           "browser_download_url":distribution.WEB+"/releases/download/"+tag+"/"+n} for i,n in enumerate(names)]}
        return tag, expected, meta

    def read(self, meta, expected, *, module=True, ref_sha=None, body=None):
        tag = release.MODULE_TAG if module else release.TAG
        by_path = {"/releases/tags/"+tag:meta, "/git/ref/tags/"+tag:{"ref":"refs/tags/"+tag,
                   "object":{"type":"tag","sha":"a"*40}}, "/git/tags/"+"a"*40:{"object":{"type":"commit","sha":ref_sha or self.source}}}
        def fetch(url):
            return Body(url.rsplit("/",1)[1].encode() if body is None else body, url)
        with patch.object(distribution,"github",side_effect=by_path.__getitem__), patch.object(distribution,"open_public",side_effect=fetch):
            return distribution.readback(tag,self.source,expected,prerelease=module)

    def test_exact_roles_ids_hashes_and_anonymous_bytes_for_both_tags(self):
        for module in (True,False):
            tag, expected, meta = self.fixture(module)
            f = self.read(meta,expected,module=module)
            self.assertEqual((f["tag"],set(f["assets"])),(tag,set(expected)))
            self.assertTrue(all(v["anonymousReadback"] == "PASS" for v in f["assets"].values()))
            for mutate in (lambda m:m["assets"].append(dict(m["assets"][0],name="private-test.zip")),
                           lambda m:m["assets"].pop(), lambda m:m["assets"].__setitem__(1,m["assets"][0]),
                           lambda m:m.update(draft=True),lambda m:m.update(prerelease=not module),
                           lambda m:m.update(target_commitish="main"),
                           lambda m:m["assets"][0].update(digest=None),
                           lambda m:m["assets"][0].update(browser_download_url=distribution.WEB+"/wrong-tag")):
                changed=copy.deepcopy(meta)
                mutate(changed)
                with self.subTest(module=module,meta=changed), self.assertRaises(ValueError):
                    self.read(changed,expected,module=module)
            with self.assertRaises(ValueError):
                self.read(meta,expected,module=module,ref_sha="b"*40)
            with self.assertRaises(ValueError):
                self.read(meta,expected,module=module,body=b"changed")

    def test_only_exact_ready_candidate_can_complete_website_readback(self):
        import plistlib
        version, build = release.VERSION, release.BUILD
        dmg = {"byteCount": 512, "sha256": "2" * 64}
        name = f"Nearpane-{version}-{build}-arm64.dmg"
        website = {"schemaVersion": 1, "product": "Nearpane", "architecture": "arm64",
                   "status": "READY_FOR_PUBLIC_READBACK", "version": version, "build": build, "sourceCommit": self.source,
                   "releaseURL": distribution.WEB + "/releases/tag/" + release.TAG,
                   "download": {"url": distribution.WEB + "/releases/download/" + release.TAG + "/" + name,
                                "bytes": 512, "sha256": "2" * 64}}
        def resolve(root, pending):
            reservations = {row["reviewedRevision"]: row for row in pending}
            heads = {"refs/heads/main": "1"*40}
            heads.update({f"refs/pull/{row['pullRequest']}/head": revision for revision, row in reservations.items()})
            def read(commit, path):
                if path == "website/release.json":
                    return json.dumps(website).encode()
                if path.endswith("appcast.xml"):
                    return b'<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><sparkle:version>101</sparkle:version><sparkle:shortVersionString>0.0.0</sparkle:shortVersionString></item></channel></rss>'
                host = reservations.get(commit, {"reviewedBuild": 105, "version": "0.0.1"})
                return plistlib.dumps(dict(CFBundleIdentifier="com.holdsnow.nearpane.host", CFBundleExecutable="NearpaneHost",
                    CFBundleVersion=str(host["reviewedBuild"]), CFBundleShortVersionString=host["version"]))
            return heads, read
        tools = release.release_versions
        args = (release.ROOT,(version,build),resolve)
        with self.assertRaisesRegex(ValueError, "GO manifest"):
            tools.freeze_inventory(*args)
        result = tools.release_inventory(*args, website_download=(self.source,dmg))
        expected = next(row for row in result["sources"] if row["source"] == "publicWebsite")
        with patch.object(distribution, "open_public", return_value=Body(json.dumps(website).encode(),
                          "https://nearpane.com/release.json")):
            self.assertEqual(distribution.website_readback(expected["sha256"])["status"],website["status"])
        for change in ({"sourceCommit":"9"*40}, {"build":101}, {"status":"HOLD"},
                       {"download":dict(website["download"],bytes=123)}, {"releaseURL":"https://github.com/other"}):
            with patch.dict(website,change), self.assertRaises(ValueError):
                tools.release_inventory(*args,website_download=(self.source,dmg))
        with patch.object(distribution, "open_public", return_value=Body(b"stale", "https://nearpane.com/release.json")), self.assertRaises(ValueError):
            distribution.website_readback(expected["sha256"])

    def test_plan_verifies_mandatory_local_sidecar_and_excludes_host_or_private_files(self):
        tag, expected, _ = self.fixture()
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)
            for n in expected:
                (out/n).write_bytes(n.encode())
            package={"tag":release.TAG,"moduleTag":tag,"sourceRevision":self.source,"app":{"measured":"app"},
                     "artifacts":{k:v for k,v in expected.items() if k!=release.R4_SIDECAR}}
            package["artifacts"]["private.zip"] = {"sha256":"d"*64,"byteCount":100}
            (out/"package-verification.json").write_text(json.dumps(package))
            q={"assetName":release.R4_SIDECAR,"url":release.DOWNLOAD_BASE+"/"+release.R4_SIDECAR,**expected[release.R4_SIDECAR]}
            with patch.object(release,"qualification_gate",return_value=q) as local, \
                 patch.object(release,"verify_app",return_value=package["app"]), patch.object(release,"info",return_value={}), \
                 patch.object(release.release_versions,"release_inventory",return_value={}), \
                 patch.object(release.release_versions,"verify_predecessor"), patch.object(release,"verify_r4_module_set") as modules, \
                 patch.object(distribution,"readback") as network:
                plan=release.r4_module_plan(out,public_readback=False)
                self.assertEqual(plan["assets"],expected)
                self.assertEqual(plan["hostDecision"],"NOT_RUN")
                local.assert_called_once_with(out,prepublish=True)
                modules.assert_called_once()
                network.assert_not_called()
                changed=next(iter(expected))
                (out/changed).write_bytes(b"tampered")
                with self.assertRaisesRegex(ValueError,"differs"):
                    release.r4_module_plan(out, public_readback=True)
                network.assert_not_called()
                local.side_effect=ValueError("missing real detached signature")
                with self.assertRaisesRegex(ValueError,"detached"):
                    release.r4_module_plan(out, public_readback=False)


if __name__ == "__main__":
    unittest.main()
