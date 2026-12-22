"""Upgrade one real public predecessor on an empty hosted Mac with its normal profile."""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

import r4_install_upgrade as upgrade
from r4_install_draft import committed_package, install_assets
from r4_sparkle_cloud import REPO, git_api
from r4_release_versions import reviewed_preset

require = upgrade.require
ROOT = upgrade.ROOT
SCRIPTS = upgrade.HERE
OUTPUT = ROOT / "build/r4-public-upgrade"
PREDECESSORS = {101: upgrade.PUBLIC_101, 105: upgrade.PUBLIC_105_GO, 123: None}
TRANSPORT_TAG = "nearpane-engineering-r4-sparkle-0.1.0-106-"
# The previous signed e8 candidate used a single-DMG draft and a separate
# frozen private packet. Future directly staged modules have no such dependency.
HISTORICAL_MODULE = (464106346, 464108058, 815081155,
                     "2573f7ec39cf008931691a2ff1d0fd3cdbc0671bbdb53862cae834c3d82f5578")


def download_asset(release_id, tag, asset_id, name, sha, path, token, source):
    meta = git_api(f"releases/{release_id}", token=token)
    require(meta["id"] == release_id and release_id != 462419585 and meta["draft"] is True
            and meta["prerelease"] is True and meta["published_at"] is None
            and meta["tag_name"] == tag + source[:12] and meta["target_commitish"] == source,
            "Unexpected engineering draft")
    row, = [r for r in meta["assets"] if r["id"] == asset_id]
    require(row["name"] == name and row["state"] == "uploaded" and row["digest"] == "sha256:" + sha,
            "Unexpected fixed engineering asset")
    git_api(f"releases/assets/{asset_id}", token=token, destination=path)
    require(path.stat().st_size == row["size"] and upgrade.artifact_hash(path) == sha, "Changed engineering bytes")


def download_row(row, path, token):
    git_api(f"releases/assets/{row['id']}", token=token, destination=path)
    require(path.name == row["name"] and path.stat().st_size == row["size"] and
            "sha256:" + upgrade.artifact_hash(path) == row["digest"], "Original install draft bytes differ")


def original_candidate(work, frozen, token, source):
    package = work / "package-verification.json"
    package.write_bytes(committed_package(ROOT, source, reviewed_preset(frozen)))
    release = upgrade.candidate_release_module(frozen, work)
    sealed = upgrade.document(package)
    stem = f"Nearpane-{sealed['version']}-{sealed['build']}"
    install_id = int(os.environ["INSTALL_DRAFT"])
    module_id = int(os.environ["MODULE_ASSET"])
    module_release = int(os.environ.get("MODULE_DRAFT") or install_id)
    explicit_module_sha = os.environ.get("MODULE_PACKET_SHA256", "")
    historical = module_release != install_id
    if historical:
        require((install_id, module_release, module_id, explicit_module_sha) == HISTORICAL_MODULE,
                "Only the original historical single-DMG candidate used a separate packet")
    meta = git_api(f"releases/{install_id}", token=token)
    image, module = install_assets(meta, sealed, source=source, release_id=install_id,
                                  dmg_id=int(os.environ["DMG_ASSET"]), spaces_id=None if historical else module_id)
    if expected_sha := os.environ.get("DMG_SHA256"):
        require(image["digest"] == "sha256:" + expected_sha, "DMG differs from the requested digest")
    dmg = work / image["name"]
    download_row(image, dmg, token)
    with upgrade.mounted(dmg) as enclosed:
        upgrade.cmd("/usr/bin/ditto", enclosed, work / "Nearpane.app")
    app = work / "Nearpane.app"
    for slug, folder in (("lyrics", "BundledModules"), ("riftlet", "UpgradeModules")):
        name = stem + "-" + slug + ".zip"
        shutil.copyfile(app / "Contents/Resources" / folder / name, work / name)
    name = stem + "-spaces.zip"
    if module is not None:
        require(not explicit_module_sha or module["digest"] == "sha256:" + explicit_module_sha,
                "Direct Spaces asset differs from the requested digest")
        download_row(module, work / name, token)
    else:
        packet = work / "private-transport.zip"
        download_asset(module_release, TRANSPORT_TAG, module_id, f"private-r4-sparkle-fixture-{source[:12]}.zip",
                       explicit_module_sha, packet, token, source)
        with zipfile.ZipFile(packet) as z:
            item, = [i for i in z.infolist() if i.filename == name]
            require(item.file_size == sealed["artifacts"][name]["byteCount"] and item.compress_type == zipfile.ZIP_STORED,
                    "Original Spaces enclosure differs")
            with z.open(item) as src, (work / name).open("xb") as dst:
                shutil.copyfileobj(src, dst)
        packet.unlink()
    upgrade.dump(OUTPUT / "private-install-assets.json", {
        "releaseID": install_id, "source": source, "tag": meta["tag_name"],
        "assets": [{k: row[k] for k in ("id", "name", "size", "digest")} for row in meta["assets"]],
    })
    subject = upgrade.candidate(work, release)
    inventory = upgrade.document(app / "Contents/Resources/Release/R4ReleaseInventory.json")
    website, = [row for row in inventory["sources"] if row["source"] == "publicWebsite"]
    revision = website["revision"]
    require(re.fullmatch(r"[0-9a-f]{40}", revision), "Invalid sealed public manifest revision")
    present = subprocess.run(["git", "-C", ROOT, "cat-file", "-e", revision + "^{commit}"], capture_output=True)
    if present.returncode:
        upgrade.cmd("git", "-C", ROOT, "fetch", "--depth=1", "--no-tags", "origin", revision)
    return release, subject


def public_manifest(work, build):
    revision = PREDECESSORS[build]
    sealed = None
    if revision is None:
        inventory = upgrade.document(work / "Nearpane.app/Contents/Resources/Release/R4ReleaseInventory.json")
        sealed, = [row for row in inventory["sources"] if row["source"] == "publicWebsite"]
        revision = sealed["revision"]
    raw = upgrade.cmd("git", "-C", ROOT, "show", revision + ":website/release.json")
    go = json.loads(raw)
    require(go["build"] == build, "Wrong public predecessor manifest")
    if sealed is not None:
        pin = upgrade.document(work / "package-verification.json")["app"]["predecessor"]
        require(upgrade.digest(raw) == sealed["sha256"]
                and (go["version"], go["build"], go["sourceCommit"]) ==
                (pin["version"], pin["build"], pin["sourceRevision"]), "Current predecessor differs from the sealed donor")
    return go


def install_public_zip(work, token, session, release, go):
    """Install the published current donor unchanged on the empty hosted account."""
    name = f"Nearpane-{go['version']}-{go['build']}-arm64.zip"
    tag_name = "nearpane-v" + go["version"]
    tag = git_api("releases/tags/" + tag_name, token=token)
    asset, = [row for row in tag["assets"] if row["name"] == name]
    require(tag["tag_name"] == tag_name and tag["target_commitish"] == go["sourceCommit"]
            and tag["draft"] is False and tag["prerelease"] is False
            and asset["state"] == "uploaded", "Wrong published predecessor ZIP")
    archive = work / name
    git_api(f"releases/assets/{asset['id']}", token=token, destination=archive)
    require(archive.stat().st_size == asset["size"] and asset.get("digest") in
            (None, "sha256:" + upgrade.artifact_hash(archive)), "Published predecessor ZIP bytes differ")
    require(upgrade.run_json(session.tools / "observer", "preflight")["cleanProductState"] is True
            and not os.path.lexists(upgrade.APP) and not os.path.lexists(session.root), "Requires an empty hosted account")
    with tempfile.TemporaryDirectory(prefix="original-public-zip-", dir=work) as directory:
        expanded = Path(directory).resolve()
        upgrade.cmd("/usr/bin/ditto", "-x", "-k", archive, expanded)
        original = expanded / "Nearpane.app"
        identity = upgrade.signed_app(original, release)
        require((identity["version"], identity["build"], identity["source"]) ==
                (go["version"], go["build"], go["sourceCommit"]), "Wrong signed predecessor identity")
        upgrade.APP.mkdir(mode=0o755)
        upgrade.cmd("/usr/bin/ditto", original, upgrade.APP)
    # Reuse the existing sealed-feed Ed25519, original ZIP/tree and module donor
    # verification before starting this original app or creating any profile.
    observed, _ = upgrade.predecessor_zip(archive, work, release, session.tools / "system")
    require(observed == identity, "Original public ZIP or installed predecessor changed")
    return archive, identity


def install_public(work, token, session, release, go):
    download = go["download"]
    name = f"Nearpane-{go['version']}-{go['build']}-arm64.dmg"
    url_base = f"https://github.com/{REPO}/releases/download/nearpane-v{go['version']}/"
    require(go["status"] == "GO" and download["url"] == url_base + name, "Wrong public installer manifest")
    tag = git_api("releases/tags/nearpane-v" + go["version"], token=token)
    asset, = [r for r in tag["assets"] if r["name"] == name]
    require(tag["draft"] is False and tag["prerelease"] is False and asset["digest"] == "sha256:" + download["sha256"]
            and asset["size"] == download["bytes"], "Wrong public installer")
    dmg = work / name
    git_api(f"releases/assets/{asset['id']}", token=token, destination=dmg)
    require(upgrade.artifact_hash(dmg) == download["sha256"] and dmg.stat().st_size == download["bytes"],
            "Original public installer bytes differ")
    require(upgrade.run_json(session.tools / "observer", "preflight")["cleanProductState"] is True
            and not os.path.lexists(upgrade.APP) and not os.path.lexists(session.root), "Requires an empty hosted account")
    with upgrade.mounted(dmg) as original:
        identity = upgrade.signed_app(original, release)
        require((identity["source"], identity["build"]) == (go["sourceCommit"], go["build"]), "Wrong predecessor identity")
        upgrade.APP.mkdir(mode=0o755)
        upgrade.cmd("/usr/bin/ditto", original, upgrade.APP)
    require(upgrade.predecessor(dmg, work, release) == identity, "Changed original installation")
    return dmg, identity


def module_window(session, live):
    state = upgrade.run_json(session.tools / "ui", live["pid"], upgrade.HOST, upgrade.APP, "windows")
    require(state["processBirth"] == live["birthSeconds"] * 1_000_000 + live["birthMicros"], "Manager process changed")
    for row in state["windows"]:
        if row["layer"] != 0 or not row["onScreen"]:
            continue
        number = row["number"]
        tree = session.ui(live, number, "tree")
        ids = {n["identifier"] for n in tree["nodes"]}
        if "main-nav-modules" in ids and not tree["truncated"]:
            return number, ids
    return None


def complete_module_cycle(session, installed, driver, common, evidence):
    """Continue the original 101 upgrade through its normal download/delete UI."""
    identity = installed["candidate"]["identity"]
    live = session.start(identity)
    try:
        upgrade.cmd("/usr/bin/open", upgrade.APP)
        window, ids = upgrade.until(lambda: module_window(session, live), 40)
        download = "module-download-" + upgrade.SPACES
        if download not in ids:
            nav = session.ui(live, window, "press", "main-nav-modules")
            require(nav["issued"] is True and nav["axError"] == 0,
                    "Upgraded Host did not accept module navigation")
        upgrade.until(lambda: any(row["identifier"] == download
                                 for row in session.ui(live, window, "tree")["nodes"]), 30)
        # This existing phase reads the same before/installed receipts, verifies
        # the original generation, performs the real network download and delete,
        # then normally quits the Host and checks the preserved profile.
        subprocess.run([str(value) for value in (*driver, "modules", *common, "--window", window)],
                       check=True, timeout=330)
        cycle = upgrade.document(evidence / "module-cycle.json")
        require(cycle["candidate"] == installed["candidate"]
                and cycle["generation"] == installed["before"]["generation"]
                and cycle["initial"] == installed["restart"]["moduleState"],
                "Module cycle did not continue the original upgraded profile")
        return cycle
    finally:
        # The modules phase owns the normal successful exit. If an input or
        # download fails first, return only this original Host through the same
        # signature/process-bound quit; never leave a running disposable app.
        if session.state()["hosts"]:
            session.quit(identity, live)


def prepare_predecessor(session, identity, release, work):
    catalog = upgrade.catalog_for(upgrade.APP)
    if identity["build"] == 101:
        # The public channel now serves 105. Exercise an ordinary user who
        # opted out of automatic updates so the released 101 remains the donor.
        for key in ("SUEnableAutomaticChecks", "SUAutomaticallyUpdate"):
            upgrade.cmd("/usr/bin/defaults", "write", upgrade.HOST, key, "-bool", "false")
        prefs = session.state()["preferences"]
        require(all(prefs["anyHost"].get(k) is False for k in ("SUEnableAutomaticChecks","SUAutomaticallyUpdate")),
                "Could not retain the two original update preferences")
        upgrade.dump(OUTPUT / "prior-update-preferences.json", prefs)
    live = session.start(identity)
    try:
        def modules():
            _, gen = upgrade.active_root(session.root)
            return upgrade.module_state(gen / "Nearpane/Modules", catalog, release)
        upgrade.until(lambda: upgrade.MUSIC in modules()["installed"], 45)
        if identity["build"] == 101:
            upgrade.cmd("/usr/bin/open", upgrade.APP)
            window, ids = upgrade.until(lambda: module_window(session, live), 40)
            if "module-download-" + upgrade.TRAY not in ids:
                nav = session.ui(live, window, "press", "main-nav-modules")
                require(nav["issued"] and nav["axError"] == 0, "Original manager did not accept module navigation")
            for verb, prefix in (("download", "installed"), ("delete", "removed")):
                control = "module-" + verb + "-" + upgrade.TRAY
                def has_button():
                    return any(n["identifier"] == control for n in session.ui(live, window, "tree")["nodes"])
                upgrade.until(has_button, 30)
                action = session.ui(live, window, "press", control)
                require(action["issued"] and action["axError"] == 0, "Predecessor module action failed")
                if verb == "delete":
                    _, generation = upgrade.active_root(session.root)
                    root = generation / "Nearpane/Modules"
                    def removed():
                        marker = root / (upgrade.TRAY + ".removed")
                        return (not os.path.lexists(root / "Installed" / upgrade.TRAY)
                                and upgrade.regular(marker).read_bytes() == b"removed\n")
                    upgrade.until(removed, 95)
                require(upgrade.until(lambda: upgrade.TRAY in modules()[prefix], 95), "Original module state incomplete")
                upgrade.dump(OUTPUT / ("original-" + verb + ".json"), dict(window=window, live=live,
                             action={k: action[k] for k in ("identifier","axError","actionUptime")}, modules=modules()))
    finally:
        end = session.quit(identity, live)
        upgrade.dump(OUTPUT / "original-exit.json", dict(live=live, normalExit=end))
    post_quit = upgrade.signed_app(upgrade.APP, release)
    upgrade.dump(OUTPUT / "original-stopped-identity.json", dict(before=identity, after=post_quit))
    require(identity == post_quit, "Installed public predecessor changed during ordinary shutdown")
    # Import controlled content through this predecessor's own offline lyric repository.
    # The signed Host created the generation. Never initialize a substitute profile.
    with upgrade.profile_lock(session.root):
        _, gen = upgrade.active_root(session.root)
        storage = gen / "Nearpane/Lyrics"
        cmd = [str(work / "seed-lyrics"), str(storage)]
        upgrade.cmd(*cmd)
        require(any((storage / "Bindings").glob("*.json")), "Missing original controlled lyric content")


def archive_ordinary(evidence):
    folder = evidence / "ordinary"
    if not folder.is_dir():
        return
    # Only the enrolled normal Host, its management page, and bounded samples are published.
    names = ("opening.json", "observations.json", "resources.jsonl", "navigation.json",
             "scroll-middle.json", "scroll-end.json", "reopen.json", "management.stdout", "management.stderr",
             "management/OfficialModules.json", "management/Info.plist", "management/management-index.json",
             "management/closing-seal.json", "management/host-inventory.json", "management/management-reads.jsonl",
             "management/management-preset.json", "management/observer.stderr")
    with zipfile.ZipFile(OUTPUT / "ordinary-management.zip", "x", zipfile.ZIP_DEFLATED) as archive:
        for name in names:
            file = folder/name
            if os.path.lexists(file):
                require(file.resolve(strict=True).is_relative_to(folder) and upgrade.regular(file).stat().st_size<=8*1024*1024,
                        "Unexpected ordinary management attachment")
                archive.write(file,name)


def verify_ordinary(evidence, installed):
    live = installed["cycles"][1]["live"]
    stopped = installed["cycles"][1]["exit"]
    raw = upgrade.document(evidence/"ordinary/observations.json")
    require(raw["target"]==live and raw["run"]==installed["run"] and raw["candidate"]==installed["candidate"]
            and all(stopped[k]==live[k] for k in ("pid","birthSeconds","birthMicros"))
            and stopped["normalRequestAccepted"] is True and stopped["kernelWaitStatus"]==0,
            "Ordinary measurements did not span the same second normal launch and exit")
    facts = raw["measurements"]
    require(all(facts[k]["observed"] is True for k in ("resources","management")),
            "Incomplete ordinary measurement; see the independent raw evidence")
    closing = upgrade.document(upgrade.regular(evidence/"ordinary/management/closing-seal.json"))
    require(closing["hostPID"]==live["pid"] and closing["hostBirth"]==live["birthSeconds"]*1_000_000+live["birthMicros"]
            and closing["hostCDHash"]==live["liveCDHash"] and closing["window"]==facts["management"]["facts"]["window"],
            "Public management evidence does not belong to the second normal Host")
    from r4_hosted_ordinary import review_resources
    samples = [json.loads(r) for r in (evidence/"ordinary/resources.jsonl").read_bytes().splitlines()]
    require(facts["resources"]["facts"]==review_resources(samples,live["pid"]), "Ordinary resource samples differ")
    return dict(status="OBSERVED_ORDINARY_MANAGEMENT_AND_BOUNDED_RESOURCES", run=raw["run"],target=live,
                normalExit=stopped, measurements=facts,
                archiveSHA256=upgrade.artifact_hash(OUTPUT/"ordinary-management.zip"))


def measure(args):
    require(sys.platform == "darwin" and platform.machine() == "arm64" and os.geteuid() != 0
            and os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and os.environ.get("GITHUB_REPOSITORY") == REPO and os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4",
            "A fresh hosted macOS job is required")
    require(not args.hosted_management or args.build==105, "Use a single ordinary 105 upgrade session")
    require(not args.module_cycle or args.build == 101, "The module cycle must continue the original 101 upgrade")
    source = os.environ["TARGET_SOURCE"]
    token = os.environ.pop("GH_TOKEN")
    frozen = args.frozen.resolve(strict=True)
    OUTPUT.mkdir(parents=True, mode=0o700)
    stage = "candidate"
    try:
        with tempfile.TemporaryDirectory(prefix="nearpane-public-upgrade-") as temp:
            private_root = Path(temp).resolve()
            work = private_root / "candidate"
            work.mkdir()
            release, subject = original_candidate(work, frozen, token, source)
            go = public_manifest(work, args.build)
            stage = "build-original-content-importer"
            seed = args.seed.resolve(strict=True)
            require(upgrade.cmd("git", "-C", args.prior, "rev-parse", "HEAD").decode().strip() == go["sourceCommit"],
                    "Original content writer sources differ")
            shutil.copy2(seed, work / "seed-lyrics")
            stage = "install-public-predecessor"
            tool_dir = work / "tools"
            tool_dir.mkdir()
            session = upgrade.Session(tool_dir)
            current = PREDECESSORS[args.build] is None
            installer = install_public_zip if current else install_public
            prior, old = installer(work, token, session, release, go)
            stage = "original-module-and-content"
            prepare_predecessor(session, old, release, work)
            driver = [sys.executable, "-B", str(SCRIPTS / "r4_install_upgrade.py")]
            evidence = private_root / "profile-observations"
            common = ["--candidate", work, "--candidate-source", frozen, "--evidence", evidence]
            for phase in ("begin", "install-dmg", "installed"):
                stage = phase
                extra = (["--kind","upgrade","--installer","dmg", "--prior-zip" if current else "--prior-dmg",prior]
                         if phase == "begin" else [])
                observe = phase=="installed" and args.hosted_management
                if observe:
                    extra.append("--hosted-management")
                try:
                    subprocess.run([str(x) for x in [*driver, phase, *common, *extra]], check=True, timeout=540 if observe else 330)
                finally:
                    if observe:
                        archive_ordinary(evidence)
                    for file in evidence.glob("*.json"):
                        if not (OUTPUT / file.name).exists():
                            shutil.copyfile(file, OUTPUT / file.name)
            installed = upgrade.document(OUTPUT / "installed.json")
            upgrade.verify_run(installed, upgrade.document(work / "package-verification.json"), sparkle=False)
            require(installed["candidate"] == subject and installed["before"]["data"]["personalFiles"] > 0,
                    "Original data or candidate missing")
            if args.build == 105:
                upgrade.verify_public_105(installed["prior"])
            elif args.build == 101:
                require(installed["before"]["moduleState"]["removed"] == [upgrade.TRAY], "Prior deletion was not observed")
            else:
                upgrade.verify_published_predecessor(installed["prior"], upgrade.document(work / "package-verification.json"))
            if args.module_cycle:
                stage = "modules"
                try:
                    complete_module_cycle(session, installed, driver, common, evidence)
                finally:
                    for file in evidence.glob("*.json"):
                        if not (OUTPUT / file.name).exists():
                            shutil.copyfile(file, OUTPUT / file.name)
            result = dict(status="PASS_PUBLIC_PREDECESSOR_UPGRADE", prior=args.build,
                          source=source, run=installed["run"], scope="direct DMG install, same profile and two normal exits")
            if args.module_cycle:
                result["moduleCycle"] = "module-cycle.json"
            upgrade.dump(OUTPUT / "result.json", result)
            if args.hosted_management:
                stage="ordinary-management-and-bounded-resources"
                reviewed=verify_ordinary(evidence,installed)
                replay=upgrade.run_json(sys.executable,"-B",upgrade.SCRIPTS/"r4_management_evidence.py",
                                        "--candidate",work,"--candidate-source",frozen,"--replay",evidence/"ordinary/management")
                require(replay["host"]["hostPID"]==reviewed["target"]["pid"],"Different Host during offline management replay")
                upgrade.dump(OUTPUT/"ordinary-result.json",reviewed)
    except Exception as error:
        upgrade.dump(OUTPUT / "failure.json", dict(status="INCOMPLETE", prior=args.build, phase=stage, error=str(error)))
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", required=True, type=int, choices=PREDECESSORS)
    parser.add_argument("--frozen", required=True, type=Path)
    parser.add_argument("--prior", required=True, type=Path)
    parser.add_argument("--seed", required=True, type=Path)
    parser.add_argument("--hosted-management",action="store_true",help="Also read the second ordinary signed R4 session after the public 105 upgrade")
    parser.add_argument("--module-cycle", action="store_true",
                        help="After public module assets are available, download/delete Spaces in this same 101 profile")
    measure(parser.parse_args())
