"""Read-only checks on published Stable assets and the public website."""
import hashlib
import json
from pathlib import Path
import re
import sys
from urllib.request import urlopen
import xml.etree.ElementTree as ET

REPO = "haohongfei2001-png/nearpane"
SITE = "https://nearpane.com/"
BASE = "https://github.com/" + REPO + "/releases/download/"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def host_tag(version, build):
    # The original 24 tag is frozen at 149. Maintenance builds keep its marketing version.
    tag = "nearpane-v" + version
    return f"{tag}-b{build}" if version == "0.0.24" and int(build) > 149 else tag


def assets(release):
    tag = release["tag_name"]
    label = re.fullmatch(r"nearpane-v(\d+\.\d+\.\d+)(?:-b\d+)?", tag)
    require(label and not release["draft"] and
            not release["prerelease"], "Not a published Stable host")
    found = {}
    selected = []
    for asset in release["assets"]:
        name = asset["name"]
        match = re.fullmatch(r"Nearpane-" + re.escape(label[1]) + r"-(\d+)-arm64\.(zip|dmg)", name)
        if not match:
            continue
        build, kind = match.groups()
        require(tag == host_tag(label[1], build), "Tag does not match the asset build")
        require(kind not in found and asset["size"] > 0 and asset["state"] == "uploaded" and
                asset["browser_download_url"] == BASE + tag + "/" + name and
                re.fullmatch("sha256:[a-f0-9]{64}", asset.get("digest") or ""), "Invalid asset " + name)
        found[kind] = build
        selected.append(asset)
    require(set(found) == {"zip", "dmg"} and len(set(found.values())) == 1, "Missing or mismatched Stable pair")
    return selected


def download(release):
    for item in assets(release):
        digest = hashlib.sha256()
        total = 0
        with urlopen(item["browser_download_url"], timeout=60) as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                total += len(chunk)
                digest.update(chunk)
        require(total == item["size"] and "sha256:" + digest.hexdigest() == item["digest"],
                "Published bytes changed: " + item["name"])
        print(item["name"], total, digest.hexdigest())


def website(root):
    manifest, feed = "release.json", "updates/nearpane/appcast.xml"
    for name in (manifest, feed):
        expected = (root / name).read_bytes()
        with urlopen(SITE + name, timeout=25) as stream:
            require(stream.read(len(expected) + 1) == expected, "Website differs: " + name)
    data = json.loads((root / manifest).read_bytes())
    version, build = data["version"], str(data["build"])
    link = BASE + host_tag(version, build) + "/Nearpane-" + version + "-" + build + "-arm64."
    item = ET.parse(root / feed).find("./channel/item")
    require(data["status"] == "GO" and data["download"]["url"] == link + "dmg" and
            item is not None and item.findtext("{*}version") == build and
            item.findtext("{*}shortVersionString") == version and
            item.find("enclosure").get("url") == link + "zip", "Website and update identity differ")
    print("Public manifest and appcast match", version, build)


if __name__ == "__main__":
    if sys.argv[1] == "website":
        website(Path("website"))
    else:
        download(json.loads(Path(sys.argv[1]).read_bytes())["release"])
