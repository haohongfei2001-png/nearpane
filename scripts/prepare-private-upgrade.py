#!/usr/bin/env python3
"""Prepare a signed loopback-only Sparkle rehearsal feed locally. Never publish it."""
import argparse
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).parent / path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


feed = load("appcast", "prepare-update-appcast.py")
smoke = load("upgrade", "acceptance/private-upgrade-smoke.py")
release, require = feed.release, feed.require


def frozen_target(candidate, source):
    url = "https://" + smoke.HOSTNAME + smoke.target_path(source)
    require(int(smoke.TARGET_BUILD) > int(smoke.BASE_BUILD) and release.source_state() == (source, "clean"),
            "Check out the exact clean candidate revision")
    report = json.loads((candidate / "package-verification.json").read_bytes())
    expected = dict(format=1, version=release.VERSION, build=release.BUILD, sourceRevision=source,
                    sourceState="clean", signing="DEVELOPER_ID", notarization="ACCEPTED_APP_MODULE_AND_DMG",
                    gatekeeper="PASS")
    require(all(report.get(key) == value for key, value in expected.items()),
            "Expected the final signed, notarized and Gatekeeper-verified package for this revision")
    app = candidate / "Nearpane.app"
    require(app.is_dir() and not app.is_symlink(), "Missing frozen application")
    smoke.install.validate_app_identity(release.info(app), source)
    require(release.verify_app(app, distribution=True) == report["app"], "Signed application changed")
    release.cmd("/usr/bin/xcrun", "stapler", "validate", app)
    release.cmd("/usr/sbin/spctl", "--assess", "--type", "execute", app)
    archive = candidate / smoke.TARGET_NAME
    artifacts = report["artifacts"]
    require(archive.with_suffix(".dmg").name in artifacts and archive.name in artifacts,
            "Missing final installer or Host ZIP")
    for name, item in artifacts.items():
        path = candidate / name
        require(Path(name).name == name and path.is_file() and not path.is_symlink()
                and path.stat().st_size == item["byteCount"] and feed.sha(path) == item["sha256"],
                "Frozen artifact changed: " + name)
    feed.verify_host_archive(archive, app)
    return archive, dict(artifacts[archive.name], url=url)


def prepare(candidate, source, tools, tools_archive, output):
    require(sys.platform == "darwin", "Use the authorized macOS signing environment")
    require(not output.exists() and candidate not in output.parents
            and release.ROOT / "website" not in (output, *output.parents),
            "Choose a new output directory outside the candidate and website")
    archive, target = frozen_target(candidate, source)
    channel = feed.runtime.load_channel_config()
    feed.verify_tools(tools, tools_archive, channel)
    account = channel["keychainAccount"]
    with tempfile.TemporaryDirectory(prefix="nearpane-upgrade-") as temporary:
        work = Path(temporary)
        archives = work / "archives"
        archives.mkdir()
        staged = archives / archive.name
        shutil.copyfile(archive, staged)
        require(feed.sha(staged) == target["sha256"], "Staged Host ZIP changed")
        xml = work / "appcast.xml"
        feed.run_tool(tools, "generate_appcast", "--account", account,
                      "--download-url-prefix", target["url"].rsplit("/", 1)[0] + "/",
                      "--maximum-versions", "1", "--maximum-deltas", "0", "--versions", smoke.TARGET_BUILD,
                      "--link", "https://nearpane.com", "-o", xml, archives)
        signature = feed.validate_feed(xml, target)
        feed.run_tool(tools, "sign_update", "--account", account, "--verify", xml)
        feed.run_tool(tools, "sign_update", "--account", account, "--verify", staged, signature)
        require(release.source_state() == (source, "clean")
                and feed.sha(staged) == feed.sha(archive) == target["sha256"],
                "Candidate changed during signing")
        receipt = dict(scope="private_upgrade_rehearsal_only", decision="HOLD", expected_source=source,
                       draft_tag=f"nearpane-engineering-{release.VERSION}-{release.BUILD}-{source[:7]}",
                       zip_name=archive.name, upgrade_zip_sha256=target["sha256"],
                       baseline_build=smoke.BASE_BUILD, baseline_zip_sha256=smoke.BASE_SHA,
                       feed_name=smoke.FEED_NAME, upgrade_feed_sha256=feed.sha(xml), enclosure=target["url"])
        output.mkdir(mode=0o700, parents=True)
        shutil.copyfile(xml, output / smoke.FEED_NAME)
        release.write_json(output / "private-upgrade.json", receipt)
        return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("candidate", "tools-dir", "tools-archive", "output"):
        parser.add_argument("--" + flag, required=True, type=Path)
    parser.add_argument("--expected-source", required=True)
    parser.add_argument("--baseline-build", choices=tuple(smoke.BASELINES), default=smoke.BASE_BUILD)
    args = parser.parse_args()
    smoke.select_baseline(args.baseline_build)
    try:
        result = prepare(args.candidate.resolve(), args.expected_source, args.tools_dir.resolve(),
                         args.tools_archive.resolve(), args.output.resolve())
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, KeyError, feed.subprocess.SubprocessError, feed.ET.ParseError,
            feed.tarfile.TarError, feed.zipfile.BadZipFile) as error:
        sys.exit("Private rehearsal: " + str(error))
