#!/usr/bin/env python3
"""Transport only this frozen Sparkle fixture; exercise the ordinary updater on a fresh hosted Mac."""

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
import uuid
import zipfile

import r4_install_upgrade as upgrade
import r4_private_update as private
from r4_release_versions import reviewed_preset

ROOT = upgrade.ROOT
REPO = "haohongfei2001-png/nearpane"
LOW = "Nearpane-Engineering-Build100.stapled.zip"
RECORD = "measurement.json"
SEED = "Nearpane-0.0.0-101-arm64.zip"
OUTPUT = ROOT / "build/r4-sparkle-observations"
require = upgrade.require


def git_api(endpoint, *, token=None, destination=None):
    args = ["gh", "api", f"repos/{REPO}/{endpoint}"]
    environment = os.environ.copy()
    if token:
        environment["GH_TOKEN"] = token
    if destination is None:
        result = subprocess.run(args, env=environment, capture_output=True, timeout=45)
        require(result.returncode == 0, "GitHub metadata read failed")
        return json.loads(result.stdout)
    with destination.open("xb") as stream:
        result = subprocess.run(
            [*args, "-H", "Accept: application/octet-stream"],
            env=environment,
            stdout=stream,
            stderr=subprocess.DEVNULL,
            timeout=180,
        )
    require(result.returncode == 0, "GitHub asset download failed")


def zip_info(source):
    version, build = reviewed_preset(ROOT)
    require(re.fullmatch("[a-f0-9]{40}", source), "Invalid frozen source")
    return (f"Nearpane-{version}-{build}", f"nearpane-engineering-r4-sparkle-{version}-{build}-{source[:12]}")


def validate_draft(metadata, bound, uploaded, delivery):
    # Use the reviewed writer's original exact ZIP and signed XML scope.
    items = metadata["assets"]
    own = [row for row in items if row.get("name") == delivery] if delivery else []
    rest = [row for row in items if row not in own]
    private.check_draft(dict(metadata, assets=rest), bound, uploaded)
    require(
        (not delivery and not own)
        or (
            len(own) == 1
            and own[0]["state"] == "uploaded"
            and type(own[0]["size"]) is int
            and 0 < own[0]["size"] < 150_000_000
            and re.fullmatch("sha256:[a-f0-9]{64}", own[0]["digest"])
        ),
        "Wrong private fixture transport",
    )
    return own[0] if own else None


def fixture_name(source):
    return f"private-r4-sparkle-fixture-{source[:12]}.zip"


def transport(args):
    candidate = args.candidate.resolve(strict=True)
    release = upgrade.candidate_release_module(args.frozen_source, candidate)
    subject, pkg, target, _ = private.candidate_archive(candidate, release)
    plan = args.plan.absolute()
    session = plan.parent
    binding = private.measurement_binding(plan, candidate, release)
    bound = json.loads(private.private_bytes(plan))["bound"]
    original = json.loads(private.private_bytes(session / "engineering-baseline.json"))
    lowzip = upgrade.regular(Path(original["archive"]))
    require(
        lowzip.name == LOW and lowzip.parent.parent == session and release.sha(lowzip) == original["archiveSHA256"],
        "Wrong original stapled engineering enclosure",
    )
    uploaded = json.loads(private.private_bytes(session / "feed/feed-upload.json"))
    receipt = dict(
        binding=binding,
        uploaded=uploaded,
        bound=bound,
        lowArchiveSHA256=original["archiveSHA256"],
        compiledBaselineSHA256=original["compiledHostSHA256"],
        targetHostCDHash=subject["hostCDHash"],
    )

    def meta():
        return git_api(f"releases/{bound['release']}")

    validate_draft(meta(), bound, uploaded, None)
    name = fixture_name(bound["source"])
    destination = session / name
    stem, _ = zip_info(bound["source"])
    # The unchanged installer observer validates the signed DMG and all three
    # module ZIPs as well as the actual Sparkle target; carry its exact inputs.
    expected = {f"{stem}-arm64.dmg", *(f"{stem}-{module}.zip" for module in ("lyrics", "riftlet", "spaces"))}
    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_STORED) as packet:
        packet.write(lowzip, LOW)
        for filename in sorted(expected):
            path = upgrade.regular(candidate / filename)
            record = pkg["artifacts"][filename]
            require(
                path.stat().st_size == record["byteCount"] and release.sha(path) == record["sha256"],
                "Different frozen installer/module input",
            )
            packet.write(path, filename)
        packet.write(upgrade.regular(candidate / "package-verification.json"), "package-verification.json")
        packet.writestr(RECORD, json.dumps(receipt, sort_keys=True))
    validate_draft(meta(), bound, uploaded, None)
    result = subprocess.run(
        ["gh", "release", "upload", bound["tag"], str(destination), "--repo", REPO], capture_output=True, timeout=180
    )
    require(result.returncode == 0, "Private fixture upload failed")
    row = validate_draft(meta(), bound, uploaded, name)
    require(
        row["digest"] == "sha256:" + release.sha(destination) and row["size"] == destination.stat().st_size,
        "Private transport readback mismatch",
    )
    return {
        "draft": bound["release"],
        "target": bound["asset"],
        "feed": uploaded["feedAssetID"],
        "fixture": row["id"],
        "fixtureSHA256": row["digest"][7:],
        "qualificationGranted": False,
    }


def metadata_inputs(meta, source, zip_id, zip_sha, release_id):
    stem, tag = zip_info(source)
    (target,) = [r for r in meta["assets"] if r["id"] == zip_id]
    require(
        meta["id"] == release_id
        and release_id != private.OLD_DRAFT
        and target["digest"] == "sha256:" + zip_sha
        and target["name"] == stem + "-arm64.zip",
        "Wrong GitHub original target",
    )
    (feed,) = [
        r
        for r in meta["assets"]
        if re.fullmatch(r"engineering-private-appcast-\d{8}T\d{6}Z-[a-f0-9]{8}\.xml", r["name"])
    ]
    bound = dict(
        release=release_id,
        asset=zip_id,
        sha=zip_sha,
        source=source,
        tag=tag,
        size=target["size"],
        name=target["name"],
    )
    uploaded = dict(
        releaseID=release_id,
        feedAssetID=feed["id"],
        feedName=feed["name"],
        feedBytes=feed["size"],
        feedSHA256=feed["digest"].removeprefix("sha256:"),
        releaseMustRemainDraft=True,
    )
    return bound, uploaded, validate_draft(meta, bound, uploaded, fixture_name(source))


def extract_packet(path, work, stem):
    expected = {
        RECORD,
        LOW,
        "package-verification.json",
        stem + "-arm64.dmg",
        *(f"{stem}-{m}.zip" for m in ("lyrics", "riftlet", "spaces")),
    }
    with zipfile.ZipFile(path) as packet:
        names = packet.namelist()
        require(
            len(names) == len(expected)
            and set(names) == expected
            and all(
                i.compress_type == zipfile.ZIP_STORED and 0 < i.file_size < 100_000_000 for i in packet.infolist()
            ),
            "Unexpected private transport inventory",
        )
        for name in names:
            with (work / name).open("xb") as out, packet.open(name) as inp:
                shutil.copyfileobj(inp, out)
    return json.loads((work / RECORD).read_bytes())


def public_seed(work, token, session, release):
    metadata = git_api("releases/tags/nearpane-v0.0.0", token=token)
    (asset,) = [r for r in metadata["assets"] if r["name"] == SEED]
    require(
        metadata["draft"] is False and asset["digest"] == "sha256:" + private.PUBLIC_101_ZIP, "Wrong public 101 seed"
    )
    archive = work / SEED
    git_api(f"releases/assets/{asset['id']}", token=token, destination=archive)
    require(
        release.sha(archive) == private.PUBLIC_101_ZIP
        and not os.path.lexists(upgrade.APP)
        and not session.root.exists()
        and not session.state()["hosts"],
        "Require the original public ZIP on a fresh runner",
    )
    seed = work / "seed"
    seed.mkdir()
    upgrade.cmd("/usr/bin/ditto", "-x", "-k", archive, seed)
    identity = upgrade.signed_app(seed / "Nearpane.app", release)
    require(
        (identity["version"], identity["build"], identity["host"], identity["cdhash"])
        == (
            "0.0.0",
            101,
            "7da7acd9b94dfe71e9a069e063fe98ce62d23b114792db0ec29ee4670634654b",
            "129c071964a6c3f9e5f78d0f841c47c497b71b05",
        ),
        "Wrong enrolled public profile seed",
    )
    upgrade.cmd("/usr/bin/ditto", seed / "Nearpane.app", upgrade.APP)
    require(upgrade.signed_app(upgrade.APP, release) == identity, "Public seed installation differs")
    target = session.start(identity)
    try:

        def initialized():
            _, gen = upgrade.active_root(session.root)
            return (
                upgrade.MUSIC
                in upgrade.module_state(gen / "Nearpane/Modules", upgrade.catalog_for(upgrade.APP), release)[
                    "installed"
                ]
            )

        upgrade.until(initialized, 45)
    finally:
        exit_ = session.quit(identity, target)
    require(
        upgrade.signed_app(upgrade.APP, release) == identity and not session.state()["hosts"],
        "Unexpected replacement of profile seed",
    )
    upgrade.dump(OUTPUT / "profile-seed.json", dict(live=target, normalExit=exit_, identity=identity))
    # Only retire this freshly installed exact seed in this one-use hosted VM.
    parked = upgrade.APP.parent / ("." + uuid.uuid4().hex + ".parked-101.app")
    os.rename(upgrade.APP, parked)


def ready_window(session, live):
    target = [live["pid"], upgrade.HOST, upgrade.APP]
    current = upgrade.run_json(session.tools / "ui", *target, "windows")
    require(
        current["pid"] == live["pid"]
        and current["processBirth"] == live["birthSeconds"] * 1_000_000 + live["birthMicros"],
        "Management window process identity changed",
    )
    for row in current["windows"]:
        if not (row.get("onScreen") and row.get("layer") == 0):
            continue
        number = row["number"]
        try:
            nodes = session.ui(live, number, "tree")["nodes"]
        except ValueError:
            continue
        ids = {n["identifier"] for n in nodes}
        if "np.update.status" in ids:
            return number
        if "settings-nav-app" in ids:
            result = session.ui(live, number, "press", "settings-nav-app")
            require(
                result.get("issued") is True and result.get("axError") == 0, "Could not open application settings"
            )
            return number
    return None


def safe_copy(path):
    require(path.name in {"before.json", "sparkle-ready.json", "installed.json"}, "Unexpected observation export")
    raw = path.read_bytes()
    require(
        len(raw) < 1_000_000
        and b"release-assets.githubusercontent.com" not in raw
        and b"X-Amz-" not in raw
        and b"jwt=" not in raw
        and b"ghs_" not in raw
        and b"ghp_" not in raw,
        "Private URL or credential in observation",
    )
    upgrade.dump(OUTPUT / path.name, json.loads(raw))


def measure(args):
    require(
        sys.platform == "darwin"
        and platform.machine() == "arm64"
        and os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
        and os.environ.get("GITHUB_REPOSITORY") == REPO
        and os.geteuid() != 0
        and os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4",
        "Fresh GitHub-hosted macOS required",
    )
    token = os.environ.pop("GH_TOKEN")
    source = os.environ["TARGET_SOURCE"]
    frozen = args.frozen_source.resolve(strict=True)
    zip_id = int(os.environ["TARGET_ZIP_ID"])
    zip_sha = os.environ["TARGET_ZIP_SHA256"]
    rid = int(os.environ["MEASUREMENT_DRAFT"])
    require(
        re.fullmatch("[a-f0-9]{40}", source)
        and re.fullmatch("[a-f0-9]{64}", zip_sha)
        and rid != private.OLD_DRAFT
        and rid > 0
        and zip_id > 0,
        "Wrong frozen GitHub asset inputs",
    )
    require(upgrade.cmd("git", "-C", frozen, "rev-parse", "HEAD").decode().strip() == source, "Wrong frozen checkout")
    upgrade.cmd("git", "-C", ROOT, "fetch", "--no-tags", "--depth=1", frozen, "HEAD")
    OUTPUT.mkdir(parents=True, mode=0o700)
    stage = "read-private-draft"
    try:
        with tempfile.TemporaryDirectory(prefix="r4-sparkle-hosted-") as scratch:
            private_root = Path(scratch).resolve()
            work = private_root / "candidate"
            work.mkdir()
            evidence = private_root / "profile-observations"
            evidence.mkdir(mode=0o700)
            metadata = git_api(f"releases/{rid}", token=token)
            bound, feed, row = metadata_inputs(metadata, source, zip_id, zip_sha, rid)
            packet = work / "packet.zip"
            git_api(f"releases/assets/{row['id']}", token=token, destination=packet)
            require(upgrade.artifact_hash(packet) == row["digest"][7:], "Private fixture bytes differ")
            stage = "verify-original-inputs"
            stem, _ = zip_info(source)
            record = extract_packet(packet, work, stem)
            binding = record["binding"]
            require(
                record["bound"] == bound
                and record["uploaded"].items() >= feed.items()
                and binding["releaseID"] == rid
                and binding["targetAssetID"] == zip_id
                and binding["feedAssetID"] == feed["feedAssetID"]
                and binding["source"] == source
                and binding["archiveSHA256"] == zip_sha
                and binding["feedSHA256"] == feed["feedSHA256"]
                and record["lowArchiveSHA256"] == upgrade.artifact_hash(work / LOW),
                "Unrelated engineering fixture",
            )
            release = upgrade.candidate_release_module(frozen, work)
            archive = work / bound["name"]
            git_api(f"releases/assets/{zip_id}", token=token, destination=archive)
            require(
                release.sha(archive) == zip_sha and archive.stat().st_size == bound["size"], "Changed original ZIP"
            )
            upgrade.cmd("/usr/bin/ditto", "-x", "-k", archive, work)
            official = upgrade.candidate(work, release)
            private.candidate_archive(work, release)
            require(official["identity"]["cdhash"] == record["targetHostCDHash"], "Wrong official Host")
            tools = work / "tools"
            tools.mkdir()
            session = upgrade.Session(tools)
            stage = "create-original-profile"
            public_seed(work, token, session, release)
            stage = "enroll-original-low-host"
            low = work / "low"
            low.mkdir()
            upgrade.cmd("/usr/bin/ditto", "-x", "-k", work / LOW, low)
            # Inspect the signature before the first run of the engineering baseline.
            release.bundle_signature(low / "Nearpane.app", upgrade.HOST, distribution=True)
            require(
                release.inventory_digest(low / "Nearpane.app") == binding["tree"]
                and not os.path.lexists(upgrade.APP),
                "Wrong engineering baseline tree",
            )
            upgrade.cmd("/usr/bin/ditto", low / "Nearpane.app", upgrade.APP)
            old = upgrade.host_child(release, binding)
            run = str(uuid.uuid4())
            before = dict(
                schema=1,
                kind="sparkle-engineering",
                candidate=official,
                canonicalInstallation=str(upgrade.APP),
                run=run,
                uid=os.getuid(),
                prior=old,
                before=session.snapshot(upgrade.catalog_for(upgrade.APP), release, run),
            )
            require(before["before"]["moduleState"]["installed"], "Missing real prior module/profile")
            upgrade.dump(evidence / "before.json", before)
            safe_copy(evidence / "before.json")
            stage = "observe-ready-update"
            live = session.start(old)
            upgrade.cmd("/usr/bin/open", upgrade.APP)
            window = upgrade.until(lambda: ready_window(session, live), 50)

            def offered():
                rows = session.ui(live, window, "tree")["nodes"]
                return any(r["identifier"] == "np.update.install-now" and r.get("enabled") is True for r in rows)

            upgrade.until(offered, 120)
            stage = "normal-quit-and-sparkle-install"
            driver = [sys.executable, "-B", str(upgrade.HERE / "r4_install_upgrade.py")]
            arguments = ["--candidate", str(work), "--candidate-source", str(frozen), "--evidence", str(evidence)]
            upgrade.cmd(*driver, "sparkle-ready", *arguments, "--window", str(window), timeout=200)
            safe_copy(evidence / "sparkle-ready.json")
            stage = "restart-and-profile-continuity"
            upgrade.cmd(*driver, "installed", *arguments, timeout=220)
            receipt = json.loads((evidence / "installed.json").read_bytes())
            upgrade.verify_run(receipt, json.loads((work / "package-verification.json").read_bytes()), sparkle=True)
            require(receipt["before"] == before["before"], "Archived original profile changed")
            safe_copy(evidence / "installed.json")
            stage = "complete"
    finally:
        # These safe operational labels contain no URL, personal data or credential.
        upgrade.dump(
            OUTPUT / "measurement-status.json",
            dict(
                stage=stage,
                status="PASS" if stage == "complete" else "HOLD",
                source=source,
                privateDraft=rid,
                originalZIP=zip_id,
                archiveSHA256=zip_sha,
            ),
        )
    return {"scope": "private-engineering-Sparkle", "stage": stage}


def main():
    os.umask(0o077)
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="op", required=True)
    t = sub.add_parser("transport")
    t.add_argument("--plan", type=Path, required=True)
    t.add_argument("--candidate", type=Path, required=True)
    for parser in (t, sub.add_parser("measure")):
        parser.add_argument("--frozen-source", type=Path, required=True)
    args = p.parse_args()
    try:
        print(json.dumps(transport(args) if args.op == "transport" else measure(args), indent=2))
    except Exception as error:
        # URL-bearing network exceptions or Sparkle output must not leave the private session.
        print(
            "Private Sparkle measurement stopped: "
            + (str(error) if type(error) is ValueError and "://" not in str(error) else type(error).__name__),
            file=sys.stderr,
        )
        raise SystemExit(1) from None


if __name__ == "__main__":
    main()
