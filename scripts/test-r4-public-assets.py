#!/usr/bin/env python3
"""Offline tests of the two R4 tags; no signing, keychain, or network."""
import copy
import hashlib
import importlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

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
