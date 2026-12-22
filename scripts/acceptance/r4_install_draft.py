"""Admit the exact notarized R4 installer and optional sibling module in a private draft."""
import json
import re
import subprocess


def require(ok, message):
    if not ok:
        raise ValueError(message)


def committed_package(root, source, preset):
    version, build = preset
    require(re.fullmatch(r"[0-9a-f]{40}", source) and type(build) is int and build > 0,
            "Missing original source or build")
    path = f"engineering/verification/independent-stage/r4-{build}-signed-{source[:8]}/package-verification.json"
    raw = subprocess.check_output(["git", "-C", root, "show", "HEAD:" + path], timeout=60)
    package = json.loads(raw)
    require(type(package["build"]) is int and
            (package["version"], package["build"], package["sourceRevision"]) == (version, build, source)
            and package["notarization"] == "ACCEPTED_APP_MODULE_AND_DMG", "Different original notarized candidate")
    return raw


def install_assets(release, package, *, source, release_id, dmg_id, spaces_id=None):
    require(re.fullmatch(r"[0-9a-f]{40}", source) and
            re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", package["version"]) and type(package["build"]) is int and package["build"] > 0 and
            (package["sourceRevision"], package["sourceState"], package["signing"]) == (source, "clean", "DEVELOPER_ID") and package["installer"]["appStapled"] is True,
            "Expected the committed final R4 package receipt for this source")
    version_build = f"{package['version']}-{package['build']}"
    stem = "Nearpane-" + version_build
    dmg_name = stem + "-arm64.dmg"
    spaces_name = stem + "-spaces.zip"
    expected = {dmg_name: dmg_id}
    if spaces_id is not None:
        expected[spaces_name] = spaces_id
    require(type(release_id) is int and release_id > 0 and release_id not in {462419585, 464108058} and
            release["id"] == release_id and release["draft"] is True and release["prerelease"] is True and
            release["published_at"] is None and release["target_commitish"] == source and
            release["tag_name"] == f"nearpane-engineering-r4-install-{version_build}-{source[:12]}",
            "Wrong unpublished R4 install draft or frozen source")
    if release_id == 464106346:
        require(source == "e8b83b9bc78c4889538839c9e39c80f564a562e2" and
                dmg_id == 815040180 and spaces_id is None, "Frozen single-DMG draft changed")
    require(all(type(n) is int and n > 0 for n in expected.values()) and len(set(expected.values())) == len(expected),
            "Each original install asset requires its own fixed GitHub ID")
    rows = release["assets"]
    require(len(rows) == len(expected) and {r.get("name") for r in rows} == expected.keys(),
            "Unexpected asset in the R4 install draft")
    by_name = {row["name"]: row for row in rows}
    for name, asset_id in expected.items():
        row, sealed = by_name[name], package["artifacts"][name]
        require(type(row["id"]) is int and row["id"] == asset_id and row["state"] == "uploaded" and
                type(row["size"]) is int and type(sealed["byteCount"]) is int and
                0 < row["size"] == sealed["byteCount"] <= 512 * 1024 * 1024 and
                re.fullmatch(r"[0-9a-f]{64}", sealed["sha256"]) and row.get("digest") == "sha256:" + sealed["sha256"],
                "Install asset differs from its sealed size, digest or original GitHub ID")
    if spaces_id is not None:
        item, = [row for row in package["modules"] if row["id"] == "com.holdsnow.nearpane.desktop"]
        sealed = package["artifacts"][spaces_name]
        require(item["archiveName"] == spaces_name and item["sha256"] == sealed["sha256"] and
                type(item["byteCount"]) is int and item["byteCount"] == sealed["byteCount"],
                "Spaces archive differs from the original signed module catalog")
    return by_name[dmg_name], by_name.get(spaces_name)
