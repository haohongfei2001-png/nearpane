"""Bind the R4 freeze to reviewed Swift literals and current, immutable Git manifests."""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
import urllib.error
import urllib.parse
from xml.etree import ElementTree

import r4_public_assets as public_assets

REPOSITORY = "https://github.com/haohongfei2001-png/nearpane.git"
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
def require(ok, message):
    if not ok:
        raise ValueError(message)


def reviewed_predecessors(root):
    """Read the catalog identities that the actual Host accepts, without a second version list."""
    preset = (root / "Sources/NearpaneCore/PublicReleasePreset.swift").read_text()
    version = re.findall(r'^    static let currentVersion = "(\d+\.\d+\.\d+)"$', preset, re.M)
    build = re.findall(r'^    static let currentBuild = ([1-9]\d*)$', preset, re.M)
    require(len(version) == len(build) == 1, "Missing reviewed public Host identity")
    source = (root / "Sources/NearpaneCore/OfficialModules.swift").read_text()
    body = re.search(r'static func predecessorVersion\(for build: Int\) -> String\? \{\s*switch build \{(.*?)\n        \}', source, re.S)
    require(body is not None, "Missing reviewed Host catalog compatibility")
    versions = {}
    for line in body[1].splitlines():
        line = line.split("//", 1)[0].strip()
        if not line or line == "default: nil":
            continue
        if line == "case PublicReleasePreset.currentBuild: PublicReleasePreset.currentVersion":
            builds, marketing = [int(build[0])], version[0]
        else:
            case = re.fullmatch(r'case ([1-9]\d*)(?:\.\.\.([1-9]\d*))?: "(\d+\.\d+\.\d+)"', line)
            require(case is not None, "Unrecognized reviewed Host catalog compatibility")
            first, last = int(case[1]), int(case[2] or case[1])
            require(first <= last <= int(build[0]), "Invalid reviewed Host catalog range")
            builds, marketing = range(first, last + 1), case[3]
        for number in builds:
            require(number not in versions, "Duplicate reviewed Host catalog identity")
            versions[number] = marketing
    require(versions.get(int(build[0])) == version[0], "Current Host catalog identity is missing")
    return versions


# Format compatibility comes from Swift. Publication authority still comes from
# the live release inventory and the signed, stapled donor's original catalog.
PREDECESSOR_VERSIONS = reviewed_predecessors(Path(__file__).resolve().parents[1])


def supported_predecessor(version, build):
    return isinstance(version, str) and type(build) is int and PREDECESSOR_VERSIONS.get(build) == version


def reviewed_preset(root):
    # Swift also compiles these two literals into the Host and qualification tool.
    swift = (root / "Sources/NearpaneCore/PublicReleasePreset.swift").read_text()
    versions = re.findall(r'^    public static let r4Version = "(\d+\.\d+\.\d+)"$', swift, re.M)
    builds = re.findall(r"^    public static let r4Build = ([1-9]\d*)$", swift, re.M)
    require(len(versions) == len(builds) == 1, "R4 needs one literal marketing version and build in the reviewed preset")
    return versions[0], int(builds[0])


def tracks(root):
    doc = json.loads((root / "Dependencies/nearpane-release-tracks.json").read_bytes())
    rows = doc.get("pending")
    require(doc.get("schema") == 1 and isinstance(rows, list) and all(
        isinstance(r, dict) and type(r.get("pullRequest")) is int and r["pullRequest"] > 0
        and re.fullmatch(r"\d+\.\d+\.\d+", r.get("version", ""))
        and type(r.get("reviewedBuild")) is int and r["reviewedBuild"] > 0
        and re.fullmatch(r"[a-f0-9]{40}", r.get("reviewedRevision", "")) for r in rows)
        and len({r["pullRequest"] for r in rows}) == len(rows), "Invalid reviewed release tracks")
    return rows


def manifests(root, revisions):
    def git(*args):
        return subprocess.check_output(["git", "-C", root, *args], timeout=90)
    refs = ["refs/heads/main", *["refs/pull/%d/head" % row["pullRequest"] for row in revisions]]
    heads = {}
    for line in git("ls-remote", "--refs", REPOSITORY, *refs).decode().splitlines():
        sha, ref = line.split("\t")
        require(ref in refs and ref not in heads and re.fullmatch(r"[a-f0-9]{40}", sha), "Unexpected release source reference")
        heads[ref] = sha
    require(set(heads) == set(refs), "A reviewed release source is unavailable")
    for sha in sorted(set(heads.values())):
        if subprocess.run(["git", "-C", root, "cat-file", "-e", sha + "^{commit}"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            git("fetch", "--no-tags", "--no-write-fetch-head", REPOSITORY, sha)
    for row, ref in zip(revisions, refs[1:]):
        git("merge-base", "--is-ancestor", row["reviewedRevision"], heads[ref])
    return heads, lambda sha, path: git("show", sha + ":" + path)


def checked_website_download(manifest, candidate, source, artifact):
    version, build = candidate
    web = "https://github.com/haohongfei2001-png/nearpane"
    tag = "nearpane-v" + version
    name = f"Nearpane-{version}-{build}-arm64.dmg"
    download = manifest.get("download", {})
    require(manifest.get("schemaVersion") == 1 and manifest.get("product") == "Nearpane"
            and manifest.get("status") in ("READY_FOR_PUBLIC_READBACK", "GO")
            and (manifest.get("version"), manifest.get("build"), manifest.get("sourceCommit")) == (version, build, source)
            and manifest.get("architecture") == "arm64" and manifest.get("releaseURL") == f"{web}/releases/tag/{tag}"
            and download.get("url") == f"{web}/releases/download/{tag}/{name}"
            and download.get("sha256") == artifact["sha256"] and download.get("bytes") == artifact["byteCount"],
            "The public website download must identify this exact measured Host, tag and DMG")


def published_predecessor(root, manifest, feed_raw):
    """A legacy READY label needs publication facts, not a rewritten GO claim."""
    version, build, source = manifest["version"], manifest["build"], manifest["sourceCommit"]
    download = manifest.get("download", {})
    require(isinstance(download, dict) and type(download.get("bytes")) is int and download["bytes"] > 0
            and isinstance(download.get("sha256"), str) and re.fullmatch(r"[a-f0-9]{64}", download["sha256"]),
            "Invalid published predecessor download")
    checked_website_download(manifest, (version, build), source,
                             {"sha256": download["sha256"], "byteCount": download["bytes"]})
    tag = "nearpane-v" + version
    try:
        release = public_assets.github("/releases/latest")
    except urllib.error.HTTPError as error:
        if error.code not in (403, 429):
            raise
        # A public endpoint may exhaust its anonymous quota. Keep credentials
        # inside gh and apply exactly the same public identity checks below.
        result = subprocess.run(["gh", "api", "--hostname", "github.com",
                                 "repos/" + public_assets.REPO + "/releases/latest"],
                                capture_output=True, timeout=75)
        require(result.returncode == 0 and 0 < len(result.stdout) <= 2_000_000,
                "Published predecessor metadata is unavailable")
        release = json.loads(result.stdout)
    require(isinstance(release, dict) and release.get("tag_name") == tag
            and release.get("target_commitish") == source and release.get("draft") is False
            and release.get("prerelease") is False and release.get("published_at")
            and type(release.get("id")) is int and release["id"] > 0
            and release.get("html_url") == manifest["releaseURL"], "Wrong published predecessor Release or source")
    ref = "refs/tags/" + tag
    lines = subprocess.check_output(["git", "-C", root, "ls-remote", "--tags", REPOSITORY, ref, ref + "^{}"],
                                    timeout=90).decode().splitlines()
    refs = dict((name, sha) for sha, name in (line.split("\t") for line in lines))
    require(ref in refs and len(refs) == len(lines) and set(refs) <= {ref, ref + "^{}"}
            and all(re.fullmatch(r"[a-f0-9]{40}", sha) for sha in refs.values())
            and refs.get(ref + "^{}", refs[ref]) == source, "Published predecessor tag differs from its source")
    items = [item for item in ElementTree.fromstring(feed_raw).findall("channel/item")
             if (item.findtext(SPARKLE + "shortVersionString"), item.findtext(SPARKLE + "version")) == (version, str(build))]
    require(len(items) == 1, "Published predecessor is missing or duplicated in the public appcast")
    enclosure = items[0].find("enclosure")
    prefix = f"Nearpane-{version}-{build}-arm64"
    base = public_assets.WEB + "/releases/download/" + tag + "/"
    require(enclosure is not None and enclosure.get("url") == base + prefix + ".zip"
            and re.fullmatch(r"[1-9]\d*", enclosure.get("length", "")), "Wrong published predecessor appcast asset")
    assets = release.get("assets")
    require(isinstance(assets, list), "Missing published predecessor assets")
    for name, size, digest in ((prefix + ".dmg", download["bytes"], download["sha256"]),
                              (prefix + ".zip", int(enclosure.get("length")), None)):
        matches = [asset for asset in assets if isinstance(asset, dict) and asset.get("name") == name]
        require(len(matches) == 1, "Missing or duplicate published predecessor asset: " + name)
        asset = matches[0]
        require(asset.get("state") == "uploaded" and type(asset.get("id")) is int and asset["id"] > 0
                and type(asset.get("size")) is int and asset["size"] == size
                and asset.get("browser_download_url") == base + name
                and isinstance(asset.get("digest"), str) and re.fullmatch(r"sha256:[a-f0-9]{64}", asset["digest"])
                and (digest is None or asset["digest"] == "sha256:" + digest), "Changed published predecessor asset: " + name)
    feed_url = "https://nearpane.com/updates/nearpane/appcast.xml"
    with public_assets.open_public(feed_url) as response:
        require(response.status == 200 and response.url == feed_url and response.read(len(feed_raw) + 1) == feed_raw,
                "Published predecessor appcast differs from reviewed main")
    # The API digest/size bind the reviewed manifest to this uploaded asset.
    # Establish anonymous availability without downloading the predecessor on
    # every inventory check; read_predecessor still verifies the signed/stapled donor.
    with public_assets.open_public(download["url"]) as response:
        final = urllib.parse.urlsplit(response.url)
        require(response.status == 200 and final.scheme == "https" and final.hostname in public_assets.HOSTS
                and response.headers.get("Content-Length") == str(download["bytes"]),
                "Published predecessor asset is not publicly available at its declared size")
    return {"version": version, "build": build, "sourceRevision": source,
            "tag": tag, "releaseID": release["id"],
            "feedSHA256": hashlib.sha256(feed_raw).hexdigest(),
            "assets": {asset["name"]: {"sha256": asset["digest"].removeprefix("sha256:"),
                        "byteCount": asset["size"], "url": asset["browser_download_url"]}
                       for asset in assets if isinstance(asset, dict) and asset.get("name") in (prefix + ".dmg", prefix + ".zip")}}


def release_inventory(root, candidate, resolve=manifests, *, website_download=None):
    version, build = candidate
    pending = tracks(root)
    heads, read = resolve(root, pending)
    rows = []
    def add(kind, ref, path, raw, marketing, number):
        require(type(number) is int and number > 0 and isinstance(marketing, str)
                and re.fullmatch(r"\d+\.\d+\.\d+", marketing), "Malformed release identity: " + path)
        rows.append(dict(source=kind, ref=ref, revision=heads[ref], path=path, sha256=hashlib.sha256(raw).hexdigest(),
                         version=marketing, build=number))
    def host(ref, source):
        path = "Resources/Info.plist"
        raw = read(heads[ref], path)
        app = plistlib.loads(raw)
        require(app.get("CFBundleIdentifier") == "com.holdsnow.nearpane.host" and app.get("CFBundleExecutable") == "NearpaneHost"
                and re.fullmatch(r"[1-9]\d*", app.get("CFBundleVersion", "")), "Unexpected Nearpane Host identity")
        add(source, ref, path, raw, app["CFBundleShortVersionString"], int(app["CFBundleVersion"]))
    main = "refs/heads/main"
    path = "website/release.json"
    raw = read(heads[main], path)
    go = json.loads(raw)
    legacy_ready = (website_download is None and go.get("status") == "READY_FOR_PUBLIC_READBACK"
                    and supported_predecessor(go.get("version"), go.get("build")) and go["build"] < build)
    if website_download is None:
        require(go.get("product") == "Nearpane" and (go.get("status") == "GO" or legacy_ready),
                "Public Nearpane GO manifest is unavailable")
    else:
        checked_website_download(go, candidate, *website_download)
    require(re.fullmatch(r"[a-f0-9]{40}", go.get("sourceCommit", "")), "Published Nearpane lacks a source revision")
    add("publicWebsite", main, path, raw, go["version"], go["build"])
    rows[-1]["releaseSourceRevision"] = go["sourceCommit"]
    path = "website/updates/nearpane/appcast.xml"
    raw = read(heads[main], path)
    feed = ElementTree.fromstring(raw)
    items = feed.findall("channel/item")
    require(items, "The fixed public Nearpane appcast contains no releases")
    if legacy_ready:
        published_predecessor(root, go, raw)
    for item in items:
        raw_build = item.findtext(SPARKLE + "version", "")
        require(re.fullmatch(r"[1-9]\d*", raw_build), "Invalid Nearpane feed build")
        add("publicFeed", main, path, raw, item.findtext(SPARKLE + "shortVersionString"), int(raw_build))
    host(main, "mainHost")
    for tracked in pending:
        host("refs/pull/%d/head" % tracked["pullRequest"], "pendingHost")
        require(rows[-1]["version"] == tracked["version"] and rows[-1]["build"] >= tracked["reviewedBuild"],
                "The live pending Host regressed or changed release track; review the reservation")
    highest = max(r["build"] for r in rows)
    return dict(schema=1, version=version, build=build, highestOtherBuild=highest, sources=rows)


def freeze_inventory(root, candidate, resolve=manifests):
    inventory = release_inventory(root, candidate, resolve)
    highest = inventory["highestOtherBuild"]
    require(candidate[1] > highest, f"R4 build {candidate[1]} must be greater than published and pending build {highest}")
    return inventory


def verify_predecessor(inventory, pin, *, measured_revision=None):
    published = [r for r in inventory["sources"] if r["source"] in ("publicWebsite", "publicFeed")
                 and r["build"] < inventory["build"]]
    require(all(supported_predecessor(r["version"], r["build"]) for r in published),
            "The published predecessor needs its signed module migration and direct upgrade verification")
    tracked = {(r["version"], r["build"]) for r in inventory["sources"]}
    build = pin.get("build") if pin else None
    if pin:
        require(supported_predecessor(pin.get("version"), build) and build < inventory["build"]
                and (pin["version"], build) in tracked,
                "The signed predecessor must match a reviewed release track and precede the R4 build")
    # A feed can retain several historical releases. Authenticate the latest
    # predecessor (or a newer tracked Host), rather than requiring every old
    # feed item to have the same build as a single donor catalog.
    latest = max((r["build"] for r in published), default=101)
    require(latest == 101 or (pin is not None and build >= latest),
            "Published predecessor migration is missing or the signed donor differs from the reviewed release tracks")
    for row in inventory["sources"]:
        if (row["source"] == "publicWebsite" and pin
                and (row["version"], row["build"]) == (pin["version"], build)):
            require(pin and pin.get("sourceRevision") == row["releaseSourceRevision"], "Predecessor source differs from the public GO")
    if measured_revision:
        for row in inventory["sources"]:
            if row["build"] >= inventory["build"]:
                require(row["source"] != "pendingHost" and
                        (row["version"], row["build"]) == (inventory["version"], inventory["build"]),
                        "Another release has reserved or published this R4 build; refreeze a higher build")
                if row["source"] == "publicWebsite":
                    require(row["releaseSourceRevision"] == measured_revision, "Published R4 source differs from the candidate")


def validate_inventory(data, candidate, pending):
    version, build = candidate
    require(isinstance(data, dict) and data.get("schema") == 1 and data.get("version") == version
            and data.get("build") == build and isinstance(data.get("sources"), list), "Invalid signed R4 release inventory")
    rows = data["sources"]
    wanted = {("publicWebsite", "refs/heads/main", "website/release.json"), ("publicFeed", "refs/heads/main", "website/updates/nearpane/appcast.xml"),
              ("mainHost", "refs/heads/main", "Resources/Info.plist")}
    wanted.update(("pendingHost", "refs/pull/%d/head" % r["pullRequest"], "Resources/Info.plist") for r in pending)
    require(rows and all(isinstance(r, dict) and re.fullmatch(r"[a-f0-9]{40}", r.get("revision", ""))
                         and re.fullmatch(r"[a-f0-9]{64}", r.get("sha256", "")) and re.fullmatch(r"\d+\.\d+\.\d+", r.get("version", ""))
                         and type(r.get("build")) is int and 0 < r["build"] < build for r in rows)
            and {(r.get("source"), r.get("ref"), r.get("path")) for r in rows} == wanted
            and data.get("highestOtherBuild") == max(r["build"] for r in rows), "Incomplete or conflicting signed R4 build inventory")
    for p in pending:
        matches = [r for r in rows if r["ref"] == "refs/pull/%d/head" % p["pullRequest"]]
        require(len(matches) == 1 and matches[0]["version"] == p["version"]
                and matches[0]["build"] >= p["reviewedBuild"], "The sealed pending release reservation differs")


if __name__ == "__main__":
    from pathlib import Path
    print(*reviewed_preset(Path(__file__).resolve().parents[1]))
