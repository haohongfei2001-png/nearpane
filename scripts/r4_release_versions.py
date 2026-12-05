"""Bind the R4 freeze to reviewed Swift literals and current, immutable Git manifests."""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
from xml.etree import ElementTree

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
    if website_download is None:
        require(go.get("product") == "Nearpane" and go.get("status") == "GO", "Public Nearpane GO manifest is unavailable")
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
