#!/usr/bin/env python3
"""Stage signed offline fixtures in a separate DEBUG input, before ad-hoc packaging."""
import argparse
import importlib.util
import json
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
spec = importlib.util.spec_from_file_location("public_release", ROOT / "scripts/public-release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


def stage(source, output):
    require, cmd = release.require, release.cmd
    isolated = output / "isolated/Nearpane.app"
    require(source.name == "Nearpane.app" and source.is_dir() and not isolated.exists(),
            "Expected an existing app and a fresh isolated development destination")
    require(source.resolve() not in isolated.resolve().parents, "Do not stage fixtures inside the input")
    info = release.info(source)
    require((info["CFBundleShortVersionString"], info["CFBundleVersion"]) ==
            (release.VERSION, str(release.BUILD)), "Engineering app does not match the current host")
    record = json.loads((ROOT / "docs/release/0.0.12/UPDATE-RELEASE.json").read_bytes())
    published = next(item for item in record["publicReleases"] if item["tag"] == "nearpane-modules-0.0.12-132")
    resources = source / "Contents/Resources"
    cmd("/usr/bin/ditto", "--norsrc", "--noextattr", source, isolated)
    fixtures = isolated / "Contents/Resources/DevelopmentModules"
    fixtures.mkdir()
    summary = {}
    for slug, module_id, name, preinstalled in release.MODULES:
        archive = fixtures / f"Nearpane-0.0.12-132-{slug}.zip"
        asset = published["assets"][archive.name]
        url = "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-0.0.12-132/" + archive.name
        require(asset["url"] == url, "Unexpected release URL")
        cmd("/usr/bin/curl", "--proto", "=https", "-fsSL", "--retry", "3", "--max-time", "60", "-o", archive, url)
        require(archive.stat().st_size == asset["byteCount"] and release.sha(archive) == asset["sha256"],
                "Archive differs from the published receipt")
        release.verify_module_archive_paths(archive, name)
        with tempfile.TemporaryDirectory(dir=output) as directory:
            cmd("/usr/bin/ditto", "-x", "-k", archive, directory)
            bundle = Path(directory) / name
            release.bundle_signature(bundle, "com.holdsnow.nearpane.module." + slug, distribution=True)
            info = release.info(bundle)
            require((info["NearpaneModuleID"], info["CFBundleShortVersionString"], info["CFBundleVersion"],
                     info["NearpaneMinimumHostBuild"], info["NearpaneMaximumHostBuild"]) ==
                    (module_id, "0.0.12", "132", 132, 132), "Unexpected signed module manifest")
            target = bundle / "Contents/Resources"
            if slug == "lyrics":
                release.signed_binary_inventory(bundle, distribution=True)
                release.compare_music_payloads(resources / "MediaRemote", target / "MediaRemote")
                clock = "PlaybackClockQualification.json"
                require((resources / clock).exists() == (target / clock).exists() and
                        (not (resources / clock).exists() or (resources / clock).read_bytes() == (target / clock).read_bytes()),
                        "Playback clock inputs changed")
            else:
                release.resource_payload_inventory(bundle)
                adapter = "Riftlet_RiftletAdapters.bundle"
                require(release.file_inventory(resources / adapter) == release.file_inventory(target / adapter),
                        "Screenshot adapter inputs changed")
        summary[module_id] = {"archive": archive.name, "sha256": asset["sha256"],
                              "developerID": "PASS", "inputs": "PASS", "preinstalled": preinstalled}
    release.write_json(output / "development-modules.json", {"hostBuild": release.BUILD, "fixtureBuild": 132,
                       "sourceRevision": release.source_state()[0], "archives": summary})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-app", type=Path, default=ROOT / "build/debug/Nearpane.app")
    parser.add_argument("--output", type=Path, default=ROOT / "build/stable-development")
    args = parser.parse_args()
    stage(args.source_app.resolve(), args.output.resolve())
