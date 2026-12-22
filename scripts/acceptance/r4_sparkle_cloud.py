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
import time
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


def public_seed(work, token, session, release, *, prepare_automatic=False):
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
    # Seed a real profile without letting the currently public 105 installer
    # set the previous updater's daily schedule or race the later 100 install.
    preferences = ("SUEnableAutomaticChecks", "SUAutomaticallyUpdate")

    def read_pref(key):
        return subprocess.run(["/usr/bin/defaults", "read", upgrade.HOST, key], capture_output=True)

    if prepare_automatic:
        for key in (*preferences, "SULastCheckTime"):
            require(read_pref(key).returncode == 1, "The ephemeral update preference scope is not fresh")
        for key in preferences:
            upgrade.cmd("/usr/bin/defaults", "write", upgrade.HOST, key, "-bool", "NO")
            require(read_pref(key).stdout.strip() == b"0", "Temporary seed opt-out was not observed")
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
    if prepare_automatic:
        for key in preferences:
            require(read_pref(key).stdout.strip() == b"0", "Prior update preference changed during source creation")
            upgrade.cmd("/usr/bin/defaults", "delete", upgrade.HOST, key)
            require(read_pref(key).returncode == 1, "Original empty update preference was not restored")
        require(read_pref("SULastCheckTime").returncode == 1, "Public profile seed already ran an update check")
        upgrade.dump(
            OUTPUT / "seed-update-policy.json",
            {
                "publicSeedBuild": 101,
                "seedAutomaticChecks": False,
                "seedAutomaticDownloads": False,
                "originalPreferenceAbsenceRestored": True,
                "priorLastCheckAbsent": True,
            },
        )
    # Only retire this freshly installed exact seed in this one-use hosted VM.
    parked = upgrade.APP.parent / ("." + uuid.uuid4().hex + ".parked-101.app")
    os.rename(upgrade.APP, parked)


def ready_window(session, live, navigation):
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
        # The default Modules section has the top-level Settings button.
        # Its About & Updates page exists only after that section is opened.
        for identifier in ("settings-nav-app", "main-nav-settings"):
            if identifier in ids and identifier not in navigation:
                result = session.ui(live, number, "press", identifier)
                require(
                    result.get("issued") is True and result.get("axError") == 0,
                    "Could not open the original update settings",
                )
                navigation[identifier] = {
                    "window": number,
                    "actionUptime": result["actionUptime"],
                    "axError": result["axError"],
                }
                return None  # Re-read the same real window after each navigation action.
    return None


def extra_name(source, run_id):
    require(type(run_id) is int and run_id > 0, "Hosted measurement ID required")
    return f"private-r4-sparkle-baseline-{source[:12]}-{run_id}.zip"


def split_renewal(meta, source, run_id):
    name = extra_name(source, run_id)
    rows = [row for row in meta["assets"] if row["name"] == name]
    require(len(rows) <= 1, "Unexpected repeated baseline delivery")
    if rows:
        row = rows[0]
        require(
            row["state"] == "uploaded"
            and 0 < row["size"] < 60_000_000
            and re.fullmatch("sha256:[a-f0-9]{64}", row["digest"]),
            "Invalid refreshed baseline attachment",
        )
    return dict(meta, assets=[r for r in meta["assets"] if r["name"] != name]), rows[0] if rows else None


def remaining(private_url):
    # GitHub's short RSS JWT can expire before the storage SAS. Inspect timestamps only.
    import base64
    import datetime
    from urllib.parse import parse_qs, urlsplit

    u = urlsplit(private_url)
    require(
        u.scheme == "https" and u.netloc == "release-assets.githubusercontent.com" and not u.fragment,
        "Unexpected asset origin",
    )
    q = parse_qs(u.query)
    part = q["jwt"][0].split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))
    end = min(claims["exp"], datetime.datetime.fromisoformat(q["se"][0].replace("Z", "+00:00")).timestamp())
    return end - time.time()


def active_job(run_id):
    run = git_api(f"actions/runs/{run_id}")
    require(
        run["event"] == "workflow_dispatch"
        and run["head_branch"] == "pro/independent-stage-engine-20261126"
        and run["path"] == ".github/workflows/public-release-000.yml"
        and run["status"] == "in_progress",
        "Require the actual running original PR measurement job",
    )
    head = run["head_sha"]
    require(re.fullmatch("[0-9a-f]{40}", head), "Missing hosted harness revision")
    for relative in (".github/workflows/r4-private-sparkle.yml", "scripts/acceptance/r4_sparkle_cloud.py"):
        reviewed = upgrade.cmd("git", "-C", ROOT, "hash-object", ROOT / relative).decode().strip()
        actual = git_api(f"contents/{relative}?ref={head}")
        require(
            actual["type"] == "file" and actual["sha"] == reviewed,
            "Hosted job does not use this reviewed renewal and measurement implementation",
        )
    jobs = git_api(f"actions/runs/{run_id}/jobs")["jobs"]
    matched = [
        j
        for j in jobs
        if j["name"].endswith("/ actual-upgrade") and j["status"] == "in_progress" and j.get("runner_name")
    ]
    require(
        len(matched) == 1
        and any(
            s["name"] == "Exercise the original signed update on this fresh Mac" and s["status"] == "in_progress"
            for s in matched[0]["steps"]
        ),
        "Wait for the assigned runner's actual measurement step",
    )


def renew(args):
    active_job(args.run_id)
    work = args.plan.absolute().parent
    plan = json.loads(private.private_bytes(work / "plan.json"))
    bound = plan["bound"]
    candidate = args.candidate.resolve(strict=True)
    release = upgrade.candidate_release_module(args.frozen_source, candidate)
    _, pkg, archive, _ = private.candidate_archive(candidate, release)
    require(
        pkg["sourceRevision"] == bound["source"] and release.sha(archive) == bound["sha"], "Original target changed"
    )
    feed = work / "feed"
    require(
        remaining(private.private_bytes(feed / "feed-url.txt").decode().strip()) <= 0,
        "Previous RSS URL is still valid",
    )
    uploaded = json.loads(private.private_bytes(feed / "feed-upload.json"))
    old = validate_draft(git_api(f"releases/{bound['release']}"), bound, uploaded, fixture_name(bound["source"]))
    previous_packet = upgrade.regular(work / old["name"])
    require(
        "sha256:" + release.sha(previous_packet) == old["digest"] and previous_packet.stat().st_size == old["size"],
        "Previously delivered private fixture differs",
    )
    renewal = work / f"renew-{args.run_id}"
    renewal.mkdir(mode=0o700)
    for path in [feed / "feed-url.txt", feed / "private-feed-ready.json", work / "engineering-baseline.json"]:
        upgrade.regular(path)
        shutil.copyfile(path, renewal / ("prior-" + path.name))
    expected = private.stage_sources(
        private.originals(private.OWNER), bound, archive, work, release.VERSION, release.BUILD
    )
    for name, source in expected.items():
        require(private.private_bytes(work / name) == source.encode(), "Changed private writer")
    # Resume the pinned writer's read-only URL mint, permitting exactly the one
    # already signed and locally hashed prior delivery in its full Draft census.
    fields = {k: old[k] for k in ("id", "name", "size", "digest", "state")}
    first = "def check_draft(meta, bound, uploaded):"
    code = private.once(
        expected[private.DRIVER],
        first,
        first
        + f"""
    prior = {fields!r}
    matches = [r for r in meta["assets"] if all(r.get(k)==v for k,v in prior.items())]
    require(len(matches)==1, "Previously delivered private fixture changed")
    meta = dict(meta, assets=[r for r in meta["assets"] if r["id"]!=prior["id"]])
""",
    )
    code = private.once(
        code,
        "    args = parser.parse_args()",
        "    args = parser.parse_args()\n    require(args.resume_feed, 'Read-only refresh only')",
    )
    tool = renewal / private.DRIVER
    tool.write_text(code)
    (renewal / private.SIGNER).write_text(expected[private.SIGNER])
    feed_cmd, seal_cmd = private.commands(work, archive, bound, args.identity, args.notary_profile)
    require(plan["feed"] == feed_cmd and plan["seal"] == seal_cmd, "Changed original signing parameters")
    feed_cmd[2] = str(tool)
    subprocess.run([*feed_cmd, "--resume-feed"], check=True)
    subprocess.run(seal_cmd, check=True)
    binding = private.measurement_binding(args.plan.absolute(), candidate, release)
    low = json.loads(private.private_bytes(work / "engineering-baseline.json"))
    low_zip = upgrade.regular(Path(low["archive"]))
    require(
        low_zip.name == LOW and low_zip.parent.parent == work and release.sha(low_zip) == low["archiveSHA256"],
        "Wrong refreshed lower Host",
    )
    name = extra_name(bound["source"], args.run_id)
    destination = renewal / name
    limited = dict(
        binding=binding,
        lowArchiveSHA256=low["archiveSHA256"],
        priorFixtureID=old["id"],
        priorFixtureSHA256=old["digest"][7:],
        runID=args.run_id,
    )
    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_STORED) as out:
        out.write(low_zip, LOW)
        out.writestr(RECORD, json.dumps(limited, sort_keys=True))
    active_job(args.run_id)
    validate_draft(git_api(f"releases/{bound['release']}"), bound, uploaded, old["name"])
    result = subprocess.run(
        ["gh", "release", "upload", bound["tag"], str(destination), "--repo", REPO], capture_output=True, timeout=100
    )
    require(result.returncode == 0, "Refreshed private baseline upload failed")
    meta, extra = split_renewal(git_api(f"releases/{bound['release']}"), bound["source"], args.run_id)
    validate_draft(meta, bound, uploaded, old["name"])
    require(
        extra
        and extra["digest"] == "sha256:" + release.sha(destination)
        and extra["size"] == destination.stat().st_size,
        "Refreshed baseline delivery differs",
    )
    return {
        "originalFixture": old["id"],
        "refreshedFixture": extra["id"],
        "scope": "private-baseline-only",
        "run": args.run_id,
    }


def replacement_for_runner(work, token, bound, feed, original, record, run_id):
    def read():
        meta, extra = split_renewal(git_api(f"releases/{bound['release']}", token=token), bound["source"], run_id)
        prior = validate_draft(meta, bound, feed, original["name"])
        require(prior["id"] == original["id"] and prior["digest"] == original["digest"], "Original transport changed")
        return extra

    limit = time.monotonic() + 540
    while not (extra := read()):
        require(time.monotonic() < limit, "Timed out waiting for the signed baseline for this runner")
        time.sleep(8)
    path = work / "refreshed.zip"
    git_api(f"releases/assets/{extra['id']}", token=token, destination=path)
    require(upgrade.artifact_hash(path) == extra["digest"][7:], "Refreshed transport digest differs")
    dest = work / "refreshed"
    dest.mkdir()
    with zipfile.ZipFile(path) as src:
        require(
            len(src.infolist()) == 2
            and set(src.namelist()) == {RECORD, LOW}
            and all(i.compress_type == zipfile.ZIP_STORED and 0 < i.file_size < 60_000_000 for i in src.infolist()),
            "Unexpected refresh transport contents",
        )
        new = json.loads(src.read(RECORD))
        with src.open(LOW) as inp, (dest / LOW).open("xb") as out:
            shutil.copyfileobj(inp, out)
    old = record["binding"]
    now = new["binding"]
    require(
        new["runID"] == run_id
        and new["priorFixtureID"] == original["id"]
        and new["priorFixtureSHA256"] == original["digest"][7:]
        and new["lowArchiveSHA256"] == upgrade.artifact_hash(dest / LOW)
        and old["feedURLSHA256"] != now["feedURLSHA256"]
        and old["host"] != now["host"]
        and old["tree"] != now["tree"]
        and all(
            old[k] == now[k]
            for k in (
                "source",
                "planSHA256",
                "releaseID",
                "targetAssetID",
                "feedAssetID",
                "archiveSHA256",
                "enclosureURLSHA256",
                "feedSHA256",
            )
        ),
        "Different target/feed/original scope",
    )
    return dest / LOW, now


def fresh_names(source, run):
    import datetime
    import hashlib

    stamp = datetime.datetime.fromisoformat(run["created_at"].replace("Z", "+00:00")).strftime("%Y%m%dT%H%M%SZ")
    suffix = hashlib.sha256(f"{source}-{run['id']}".encode()).hexdigest()[:8]
    return (
        f"engineering-private-appcast-{stamp}-{suffix}.xml",
        f"private-r4-sparkle-update-{source[:12]}-{run['id']}.zip",
    )


def fresh_assets(meta, names):
    selected = []
    for name in names:
        rows = [r for r in meta["assets"] if r["name"] == name]
        require(len(rows) <= 1, "Duplicate enrollment asset")
        row = rows[0] if rows else None
        if row:
            limit = 150_000 if name.endswith(".xml") else 60_000_000
            require(
                type(row["id"]) is int
                and row["id"] > 0
                and row["state"] == "uploaded"
                and 0 < row["size"] <= limit
                and re.fullmatch("sha256:[a-f0-9]{64}", row["digest"]),
                "Malformed enrollment asset",
            )
        selected.append(row)
    return dict(meta, assets=[r for r in meta["assets"] if r["name"] not in names]), selected


def row_binding(row):
    return {k: row[k] for k in ("id", "name", "size", "digest", "state")}


def original_history(meta, bound, uploaded, original, previous):
    base, extra = split_renewal(meta, bound["source"], previous)
    require(extra is not None, "Previously measured lower Host attachment missing")
    old = validate_draft(base, bound, uploaded, original["name"])
    require(row_binding(old) == row_binding(original), "Changed original private fixture")
    return [row_binding(r) for r in meta["assets"] if r["id"] != bound["asset"]]


def scoped_writer(source, historical, name):
    entry = "def check_draft(meta, bound, uploaded):"
    source = private.once(
        source,
        entry,
        entry
        + f"""
    kept={historical!r}
    for old in kept:
        require(sum(all(r.get(k)==v for k,v in old.items()) for r in meta["assets"])==1,
                "Previously measured private asset changed")
    meta=dict(meta,assets=[r for r in meta["assets"] if r["id"] not in {{old["id"] for old in kept}}])
""",
    )
    before = '''    feed_name = "engineering-private-appcast-" + datetime.datetime.now(
        datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "-" + uuid.uuid4().hex[:8] + ".xml"'''
    return private.once(source, before, f"    feed_name = {name!r}")


def fresh(args):
    active_job(args.run_id)
    original_work = args.plan.absolute().parent
    original_plan = json.loads(private.private_bytes(original_work / "plan.json"))
    bound = original_plan["bound"]
    source = bound["source"]
    old_feed = json.loads(private.private_bytes(original_work / "feed/feed-upload.json"))
    require(
        remaining(private.private_bytes(original_work / "feed/target-url.txt").decode().strip()) <= 0,
        "Original enclosure URL is still valid",
    )
    meta = git_api(f"releases/{bound['release']}")
    base, old_renewal = split_renewal(meta, source, args.previous_run)
    original = validate_draft(base, bound, old_feed, fixture_name(source))
    previous_work = original_work / f"renew-{args.previous_run}"
    candidate = args.candidate.resolve(strict=True)
    release = upgrade.candidate_release_module(args.frozen_source, candidate)
    for row, folder in ((original, original_work), (old_renewal, previous_work)):
        require(
            row
            and release.sha(upgrade.regular(folder / row["name"])) == row["digest"][7:]
            and (folder / row["name"]).stat().st_size == row["size"],
            "Original enrolled transport differs",
        )
    historical = original_history(meta, bound, old_feed, original, args.previous_run)
    run = git_api(f"actions/runs/{args.run_id}")
    rss_name, delivery_name = fresh_names(source, run)
    work = private.OWNER / f"r4-sparkle-{source[:12]}-job{args.run_id}"
    config = argparse.Namespace(
        candidate=candidate,
        output=work,
        release_id=bound["release"],
        asset_id=bound["asset"],
        helpers=private.OWNER,
        identity=args.identity,
        notary_profile=args.notary_profile,
    )
    private.plan(config, release)
    plan = json.loads(private.private_bytes(work / "plan.json"))
    require(plan["bound"] == bound, "New run must use the exact original target")
    audit = work / "retained-inputs"
    audit.mkdir(mode=0o700)
    generated = scoped_writer(private.private_bytes(work / private.DRIVER).decode(), historical, rss_name)
    compile(generated, private.DRIVER, "exec")
    (audit / private.DRIVER).write_text(generated)
    (audit / private.SIGNER).write_bytes(private.private_bytes(work / private.SIGNER))
    feed_cmd, seal_cmd = private.commands(work, candidate / bound["name"], bound, args.identity, args.notary_profile)
    require(feed_cmd == plan["feed"] and seal_cmd == plan["seal"], "Wrong original signing inputs")
    feed_cmd[2] = str(audit / private.DRIVER)
    active_job(args.run_id)
    subprocess.run(feed_cmd, check=True)
    subprocess.run(seal_cmd, check=True)
    binding = private.measurement_binding(work / "plan.json", candidate, release)
    low = json.loads(private.private_bytes(work / "engineering-baseline.json"))
    archive = upgrade.regular(Path(low["archive"]))
    require(
        archive.parent.parent == work and archive.name == LOW and release.sha(archive) == low["archiveSHA256"],
        "Fresh signed lower Host differs from this job",
    )
    received = json.loads(private.private_bytes(work / "feed/feed-upload.json"))
    require(
        received["feedName"] == rss_name
        and received["feedAssetID"] != old_feed["feedAssetID"]
        and received["feedSHA256"] != old_feed["feedSHA256"],
        "No distinct signed RSS for the expired target",
    )
    expected_feed = dict(
        id=received["feedAssetID"],
        name=rss_name,
        size=received["feedBytes"],
        digest="sha256:" + received["feedSHA256"],
        state="uploaded",
    )

    def check_remote(complete):
        m, items = fresh_assets(git_api(f"releases/{bound['release']}"), (rss_name, delivery_name))
        require(
            sorted(historical, key=lambda r: r["id"])
            == sorted(original_history(m, bound, old_feed, original, args.previous_run), key=lambda r: r["id"])
            and items[0]
            and row_binding(items[0]) == expected_feed
            and bool(items[1]) == complete,
            "Unexpected private Draft inventory",
        )
        return items[1]

    record = dict(
        binding=binding,
        lowArchiveSHA256=low["archiveSHA256"],
        priorFixtureID=original["id"],
        historical=historical,
        runID=args.run_id,
        newFeed=expected_feed,
    )
    destination = work / delivery_name
    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_STORED) as out:
        out.write(archive, LOW)
        out.writestr(RECORD, json.dumps(record, sort_keys=True))
    active_job(args.run_id)
    check_remote(False)
    result = subprocess.run(
        ["gh", "release", "upload", bound["tag"], str(destination), "--repo", REPO], capture_output=True, timeout=100
    )
    require(result.returncode == 0, "Private job fixture upload failed")
    new = check_remote(True)
    require(
        new["digest"] == "sha256:" + release.sha(destination) and new["size"] == destination.stat().st_size,
        "Private job fixture readback differs",
    )
    return {
        "scope": "one-private-sparkle-measurement",
        "run": args.run_id,
        "rss": received["feedAssetID"],
        "fixture": new["id"],
    }


def fresh_for_runner(work, token, bound, feed, original, record, previous, run):
    names = fresh_names(bound["source"], run)

    def read():
        m, (rss, packet) = fresh_assets(git_api(f"releases/{bound['release']}", token=token), names)
        history = original_history(m, bound, feed, original, previous)
        return history, rss, packet

    limit = time.monotonic() + 540
    history, rss, packet = read()
    while not (rss and packet):
        require(time.monotonic() < limit, "No signed enrollment for the current hosted job")
        time.sleep(6)
        history, rss, packet = read()
    path = work / "fresh-packet.zip"
    git_api(f"releases/assets/{packet['id']}", token=token, destination=path)
    require(upgrade.artifact_hash(path) == packet["digest"][7:], "Different private job fixture")
    dest = work / "fresh"
    dest.mkdir()
    with zipfile.ZipFile(path) as src:
        require(
            len(src.infolist()) == 2
            and set(src.namelist()) == {RECORD, LOW}
            and all(i.compress_type == zipfile.ZIP_STORED and 0 < i.file_size < 60_000_000 for i in src.infolist()),
            "Unexpected job fixture contents",
        )
        new = json.loads(src.read(RECORD))
        with src.open(LOW) as inp, (dest / LOW).open("xb") as out:
            shutil.copyfileobj(inp, out)
    prior = record["binding"]
    binding = new["binding"]
    require(
        new["runID"] == run["id"]
        and new["priorFixtureID"] == original["id"]
        and sorted(new["historical"], key=lambda r: r["id"]) == sorted(history, key=lambda r: r["id"])
        and new["newFeed"] == row_binding(rss)
        and binding["feedAssetID"] == rss["id"]
        and binding["feedSHA256"] == rss["digest"][7:]
        and new["lowArchiveSHA256"] == upgrade.artifact_hash(dest / LOW)
        and all(binding[k] == prior[k] for k in ("source", "releaseID", "targetAssetID", "archiveSHA256"))
        and all(
            binding[k] != prior[k]
            for k in ("feedAssetID", "feedSHA256", "feedURLSHA256", "enclosureURLSHA256", "host", "tree")
        ),
        "Fresh signed feed does not bind the exact original target and current job",
    )
    return dest / LOW, binding


def safe_copy(path):
    allowed = {"before.json", "ready-before-quit.json", "sparkle-ready.json", "installed.json"}
    partial = re.fullmatch(r"(?:(?:cycle|stopped-profile)-[12]|failure)-[0-9]{16,20}\.json", path.name)
    require(path.name in allowed or partial, "Unexpected observation export")
    raw = upgrade.regular(path).read_bytes()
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


def observe_phase(driver, phase, evidence, *arguments, timeout):
    require(phase in {"sparkle-ready", "installed"}, "Unexpected private upgrade phase")
    try:
        upgrade.cmd(*driver, phase, *arguments, timeout=timeout)
    finally:
        # Keep intermediate proofs and the actual guard report before the
        # private working directory is removed, including on a timeout.
        for pattern in ("ready-before-quit.json", "cycle-*.json", "stopped-profile-*.json", "failure-*.json"):
            for path in sorted(evidence.glob(pattern)):
                if not (OUTPUT / path.name).exists():
                    safe_copy(path)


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
            remote = git_api(f"releases/{rid}", token=token)
            current_run = git_api(f"actions/runs/{int(os.environ['GITHUB_RUN_ID'])}", token=token)
            current_names = fresh_names(source, current_run)
            observed, _ = fresh_assets(remote, current_names)
            prefix = f"private-r4-sparkle-baseline-{source[:12]}-"
            matches = [re.fullmatch(re.escape(prefix) + r"([0-9]+)\.zip", r["name"]) for r in observed["assets"]]
            prior = [int(m.group(1)) for m in matches if m]
            require(
                len(prior) <= 1 and (not args.startup_only or prior), "Unexpected previous hosted measurement history"
            )
            enrolled_run = prior[0] if prior else current_run["id"]
            if prior and enrolled_run != current_run["id"]:
                prior_run = git_api(f"actions/runs/{enrolled_run}", token=token)
                require(
                    prior_run.get("conclusion") == "failure"
                    and prior_run["event"] == "workflow_dispatch"
                    and prior_run["head_branch"] == "pro/independent-stage-engine-20261126"
                    and prior_run["path"] == ".github/workflows/public-release-000.yml",
                    "Require the completed original R4 measurement",
                )
            metadata, _ = split_renewal(observed, source, enrolled_run)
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
            public_seed(work, token, session, release, prepare_automatic=not args.startup_only)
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
            if args.startup_only or remaining(release.info(low / "Nearpane.app")["SUFeedURL"]) < 120:
                stage = "await-signed-baseline-for-this-assigned-runner"
                if prior and not args.startup_only and enrolled_run != current_run["id"]:
                    source_zip, binding = fresh_for_runner(
                        work, token, bound, feed, row, record, enrolled_run, current_run
                    )
                else:
                    source_zip, binding = replacement_for_runner(work, token, bound, feed, row, record, enrolled_run)
                low = work / "refreshed-low"
                low.mkdir()
                upgrade.cmd("/usr/bin/ditto", "-x", "-k", source_zip, low)
                release.bundle_signature(low / "Nearpane.app", upgrade.HOST, distribution=True)
                require(
                    release.inventory_digest(low / "Nearpane.app") == binding["tree"]
                    and (args.startup_only or remaining(release.info(low / "Nearpane.app")["SUFeedURL"]) >= 60),
                    "Fresh signed lower Host is unusable",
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
            if args.startup_only:
                import r4_sparkle_startup

                stage = "original-process-window-readback"
                r4_sparkle_startup.observe(session, old, OUTPUT)
                stage = "startup-readback-complete"
                return {"scope": "startup-readback-only", "qualificationGranted": False}
            stage = "observe-ready-update"
            live = session.start(old)
            upgrade.cmd("/usr/bin/open", upgrade.APP)
            navigation = {}
            try:
                window = upgrade.until(lambda: ready_window(session, live, navigation), 50)
            finally:
                upgrade.dump(
                    OUTPUT / "update-navigation.json",
                    {"pid": live["pid"], "cdhash": live["liveCDHash"], "actions": navigation},
                )

            stage = "wait-original-Sparkle-preparation"
            states = []

            def offered():
                rows = session.ui(live, window, "tree")["nodes"]
                authorized = {
                    "np.update.check",
                    "np.update.primary",
                    "np.update.secondary",
                    "np.update.status",
                    "np.update.install-now",
                }
                result = {r["identifier"]: r.get("enabled") for r in rows if r["identifier"] in authorized}
                vals = [
                    r.get(k)
                    for r in rows
                    if r["identifier"] == "np.update.status"
                    for k in ("title", "description", "value")
                ]
                exact = f"Nearpane {release.VERSION}（{release.BUILD}） 已准备好，将在正常退出时自动安装。也可选择现在安装并重新打开。"
                observed = {"controls": result, "readyText": exact in vals}
                if not states or states[-1] != observed:
                    states.append(observed)
                return result.get("np.update.install-now") is True and observed["readyText"]

            try:
                upgrade.until(offered, 120)
            finally:
                upgrade.dump(OUTPUT / "update-status.json", {"scope": "original-automatic-check", "states": states})
            stage = "normal-quit-and-sparkle-install"
            driver = [sys.executable, "-B", str(upgrade.HERE / "r4_install_upgrade.py")]
            arguments = ["--candidate", str(work), "--candidate-source", str(frozen), "--evidence", str(evidence)]
            observe_phase(driver, "sparkle-ready", evidence, *arguments, "--window", str(window), timeout=200)
            safe_copy(evidence / "sparkle-ready.json")
            stage = "restart-and-profile-continuity"
            observe_phase(driver, "installed", evidence, *arguments, timeout=220)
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
    renew_parser = sub.add_parser("renew")
    fresh_parser = sub.add_parser("fresh")
    fresh_parser.add_argument("--previous-run", type=int, required=True)
    for operator in (renew_parser, fresh_parser):
        operator.add_argument("--run-id", type=int, required=True)
        operator.add_argument("--identity", required=True)
        operator.add_argument("--notary-profile", required=True)
        operator.add_argument("--plan", type=Path, required=True)
        operator.add_argument("--candidate", type=Path, required=True)
    measure_parser = sub.add_parser("measure")
    measure_parser.add_argument("--startup-only", action="store_true")
    for parser in (t, renew_parser, fresh_parser, measure_parser):
        parser.add_argument("--frozen-source", type=Path, required=True)
    args = p.parse_args()
    try:
        print(
            json.dumps(
                {"transport": transport, "renew": renew, "fresh": fresh, "measure": measure}[args.op](args), indent=2
            )
        )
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
