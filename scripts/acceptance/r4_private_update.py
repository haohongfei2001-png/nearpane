#!/usr/bin/env python3
"""Stage PR 35's reviewed private Sparkle upgrade fixture for one frozen R4 ZIP."""

import argparse
import hashlib
import importlib
import importlib.util
import inspect
import json
import os
import re
import subprocess
import sys
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
previous = importlib.import_module("stage-private-upgrade-103")
require = previous.require
OWNER = previous.ACCEPTANCE
LOW = "build100-update-baseline.py"
DRIVER = "prepare-private-update-fixture.py"
SIGNER = "prepare-private-appcast.py"
OLD_DRAFT = 462419585
PUBLIC_101_ZIP = "f0ebc72a137aec2aea006e5e9fc8ffcde3ef89978a811096f6a9cdcba6559bcd"


def originals(directory):
    result = {}
    for name, digest in previous.PINS.items():
        path = directory / name
        require(path.is_file() and path.resolve() == path, "Redirected private helper: " + name)
        data = path.read_bytes()
        require(hashlib.sha256(data).hexdigest() == digest, "Reviewed helper differs: " + name)
        result[name] = data
    return result


def inspect_inputs(directory):
    originals(directory)
    # Load the enrolled predecessor's own verifier in this process only. Never
    # import its 101 packaging module into the R4 packaging process.
    loader = importlib.util.spec_from_file_location("private_upgrade_baseline", directory / LOW)
    low = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(low)
    source = low.SOURCE.resolve(strict=True)
    low.pin_existing_resolution_lock(source)
    low.source_guard(source, {})
    module = low.load_packager(source)
    final = low.verify_final(module, low.OUTPUT)
    require(
        low.sha(low.OUTPUT / "Nearpane-0.0.0-101-arm64.zip") == PUBLIC_101_ZIP,
        "Original 101 donor differs from the public release",
    )
    record = low.prepared_pin(module, OWNER / "build100-update-baseline-upgrade-001", low.OUTPUT, final)
    return {
        "source": low.SOURCE_SHA,
        "public101ZIP": PUBLIC_101_ZIP,
        "compiledBuild": 100,
        "compiledHostSHA256": record["compiledHostSHA256"],
        "preparedTreeSHA256": record["preparedAppTreeSHA256"],
        "fixturePolicySHA256": record["fixturePolicySHA256"],
        "scope": "INPUT_CHECK_ONLY",
    }


def check_draft(meta, bound, uploaded):
    require(
        meta.get("id") == bound["release"]
        and meta.get("draft") is True
        and meta.get("prerelease") is True
        and meta.get("target_commitish") == bound["source"]
        and meta.get("tag_name") == bound["tag"],
        "Only this new, exact private R4 measurement Draft is eligible",
    )
    wanted = {bound["asset"]: (bound["name"], bound["size"], bound["sha"])}
    if uploaded is not None:
        require(
            uploaded["releaseID"] == bound["release"]
            and uploaded["releaseMustRemainDraft"] is True
            and uploaded["feedAssetID"] != bound["asset"]
            and re.fullmatch(r"engineering-private-appcast-\d{8}T\d{6}Z-[0-9a-f]{8}\.xml", uploaded["feedName"])
            and re.fullmatch("[0-9a-f]{64}", uploaded["feedSHA256"])
            and type(uploaded["feedBytes"]) is int
            and 0 < uploaded["feedBytes"] < 1_000_000,
            "Wrong original private feed",
        )
        wanted[uploaded["feedAssetID"]] = (uploaded["feedName"], uploaded["feedBytes"], uploaded["feedSHA256"])
    items = meta.get("assets")
    require(
        isinstance(items, list) and len(items) == len(wanted) and {r.get("id") for r in items} == set(wanted),
        "Private measurement Draft contains other, missing or repeated assets",
    )
    for row in items:
        name, size, digest = wanted[row["id"]]
        require(
            (row.get("name"), row.get("size"), row.get("digest"), row.get("state"))
            == (name, size, "sha256:" + digest, "uploaded"),
            "Changed private measurement asset",
        )


def once(text, before, after):
    require(text.count(before) == 1, "A reviewed private helper edit no longer has a unique input")
    return text.replace(before, after)


def verify_seal_input(work, bound, url):
    import urllib.error
    import urllib.request
    from urllib.parse import urlsplit

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            return None

    feed = work / "feed"
    ready = json.loads((feed / "private-feed-ready.json").read_bytes())
    rss = (feed / "signed-feed/appcast.xml").read_bytes()
    require(
        ready["repository"] == "haohongfei2001-png/nearpane"
        and ready["targetStillDraft"] is True
        and (
            ready["releaseID"],
            ready["targetAssetID"],
            ready["sourceRevision"],
            ready["targetSHA256"],
            ready["targetBytes"],
        )
        == (bound["release"], bound["asset"], bound["source"], bound["sha"], bound["size"])
        and ready["targetHTTPSReadback"] == ready["feedHTTPSReadback"] == "PASS_EXACT_BYTES"
        and ready["feedSHA256"] == hashlib.sha256(rss).hexdigest()
        and 0 < len(rss) == ready["feedBytes"] <= 131072,
        "Wrong private feed original",
    )
    parsed = urlsplit(url)
    require(
        parsed.scheme == "https"
        and parsed.netloc == "release-assets.githubusercontent.com"
        and parsed.query
        and not parsed.fragment,
        "Wrong original GitHub asset host",
    )
    try:
        with urllib.request.build_opener(NoRedirect()).open(url, timeout=30) as response:
            require(
                response.status == 200 and response.url == url and response.read(len(rss) + 1) == rss,
                "Anonymous private RSS differs from the signed original",
            )
    except (OSError, urllib.error.URLError):
        raise ValueError("Private RSS anonymous read failed before sealing") from None


def stage_sources(raw, bound, archive, work, version, build):
    # plan.json is sorted. The generated scoped literals must survive the same round trip.
    bound = dict(sorted(bound.items()))
    require(
        bound["release"] > 0 and bound["release"] != OLD_DRAFT and bound["asset"] > 0,
        "Require this candidate's own new private Draft and exact original ZIP asset",
    )
    require(
        bound["tag"] == f"nearpane-engineering-r4-sparkle-{version}-{build}-{bound['source'][:12]}"
        and re.fullmatch("[a-f0-9]{40}", bound["source"])
        and re.fullmatch("[a-f0-9]{64}", bound["sha"])
        and bound["name"] == f"Nearpane-{version}-{build}-arm64.zip"
        and bound["size"] > 0,
        "Invalid R4 target binding",
    )
    feed = work / "feed"
    result = {}
    for name in (DRIVER, SIGNER):
        result[name] = previous.adapt(name, raw[name], build, r4_version=version).decode()
    driver = result[DRIVER]
    driver = once(driver, "def main():", inspect.getsource(check_draft) + "\n\ndef main():")
    driver = once(
        driver,
        '    stage = "validate-local-target"',
        f'''    require((args.release_id,args.target_asset_id,args.source,args.target_sha256,args.target_bytes) ==
            {(bound["release"], bound["asset"], bound["source"], bound["sha"], bound["size"])!r}
            and args.channel_config.resolve() == Path({str(SCRIPTS.parent / "Dependencies/nearpane-update-channel.json")!r})
            and args.target_zip.resolve() == Path({str(archive)!r}) and args.output.absolute() == Path({str(feed)!r}),
            "This helper is bound to its original measured R4 target and private directory")
    stage = "validate-local-target"''',
    )
    driver = once(
        driver,
        "        return result\n\n    def redirect_for",
        f"""        previous_upload = args.output / "feed-upload.json"
        check_draft(result, {bound!r}, json.loads(previous_upload.read_bytes()) if previous_upload.exists() else None)
        return result

    def redirect_for""",
    )
    result[DRIVER] = driver
    signer = result[SIGNER]
    marker = "    archive = args.archive.resolve(strict=True)"
    if marker not in signer:
        marker = "    archive = args.archive.resolve()"
    signer = once(
        signer,
        marker,
        f"""    require(args.archive.resolve() == Path({str(archive)!r}) and
            args.archive_sha256 == {bound["sha"]!r} and args.source == {bound["source"]!r} and
            args.target_url_file.resolve() == Path({str(feed / "target-url.txt")!r}) and
            args.output.absolute() == Path({str(feed / "signed-feed")!r}), "Wrong scoped private signing inputs")
{marker}""",
    )
    # The historical Sparkle fixture verifies enclosure attributes. The current
    # public-format reader also validates the matching item version elements.
    marker = '    ET.SubElement(item, "enclosure", {'
    signer = once(
        signer,
        marker,
        """    ET.SubElement(item, f"{{{SPARKLE}}}version").text = info["CFBundleVersion"]
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = info["CFBundleShortVersionString"]
"""
        + marker,
    )
    signer = once(
        signer,
        "    require(not args.output.exists(),",
        '    require(parsed.netloc == "release-assets.githubusercontent.com" and parsed.query, "Wrong engineering ZIP host")\n'
        "    require(not args.output.exists(),",
    )
    result[SIGNER] = signer
    low = raw[LOW].decode()
    marker = "    preparing = args.prepare_only or args.resume_prepare"
    low = once(
        low,
        marker,
        f"""    require(args.seal_only and args.run == "upgrade-001" and args.feed_url_file is not None
            and args.feed_url_file.resolve() == Path({str(feed / "feed-url.txt")!r}),
            "This copy only seals the original enrolled lower build for this R4 feed")
{marker}""",
    )
    low = once(low, "def main():", inspect.getsource(verify_seal_input) + "\n\ndef main():")
    low = once(
        low,
        "    seal_run = run /",
        f"    verify_seal_input(Path({str(work)!r}), {bound!r}, feed)\n    seal_run = run /",
    )
    low = once(
        low,
        '"scope": "ENGINEERING_UPDATE_100_TO_FROZEN_101_ONLY"',
        f'"scope": "PRIVATE_ENGINEERING_R4_SPARKLE", "targetSource": {bound["source"]!r}, "targetZIP": {bound["sha"]!r}',
    )
    low = once(low, '    seal_run = run / ("seal-"', f'    seal_run = Path({str(work)!r}) / ("seal-"')
    for file in ("current-seal.json", "engineering-baseline.json"):
        low = once(low, f'write_json(run / "{file}"', f'write_json(Path({str(work)!r}) / "{file}"')
    result[LOW] = low
    for name, source in result.items():
        compile(source, name, "exec")
    return result


def commands(work, zip_path, bound, identity, notary_profile):
    require(identity.strip() and notary_profile.strip(), "Both signing identity and notary profile are required")
    feed = [
        sys.executable,
        "-B",
        str(work / DRIVER),
        "--release-id",
        str(bound["release"]),
        "--target-asset-id",
        str(bound["asset"]),
        "--target-zip",
        str(zip_path),
        "--target-sha256",
        bound["sha"],
        "--target-bytes",
        str(bound["size"]),
        "--source",
        bound["source"],
        "--channel-config",
        str(SCRIPTS.parent / "Dependencies/nearpane-update-channel.json"),
        "--output",
        str(work / "feed"),
        "--minimum-validity-seconds",
        "1200",
        "--minimum-feed-validity-seconds",
        "240",
        "--execute",
    ]
    seal = [
        sys.executable,
        "-B",
        str(work / LOW),
        "--seal-only",
        "--run",
        "upgrade-001",
        "--feed-url-file",
        str(work / "feed/feed-url.txt"),
        "--identity",
        identity,
        "--keychain-profile",
        notary_profile,
        "--execute",
    ]
    return feed, seal


def private_bytes(path):
    require(
        path.resolve(strict=True) == path
        and path.is_file()
        and path.stat().st_uid == os.getuid()
        and not path.stat().st_mode & 0o077,
        "Invalid local private original",
    )
    return path.read_bytes()


def run_phase(args, release):
    plan_path = args.plan.absolute()
    work = plan_path.parent
    require(
        plan_path.name == "plan.json"
        and work.parent == OWNER.resolve(strict=True)
        and work.stat().st_uid == os.getuid()
        and not work.stat().st_mode & 0o077,
        "Require the enrolled private R4 directory",
    )
    stored = json.loads(private_bytes(plan_path))
    bound = stored["bound"]
    candidate = args.candidate.resolve(strict=True)
    subject = release.qualification_subject(candidate)
    pkg = json.loads((candidate / "package-verification.json").read_bytes())
    archive = candidate / f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip"
    require(
        stored["qualificationGranted"] is False
        and stored["targetHostCDHash"] == subject["hostCDHash"]
        and stored["originalHelpers"] == previous.PINS
        and bound["name"] == archive.name
        and bound["source"] == pkg["sourceRevision"]
        and bound["sha"] == release.sha(archive)
        and bound["size"] == archive.stat().st_size,
        "Wrong original R4 candidate/plan",
    )
    expected = stage_sources(
        originals(args.helpers.resolve(strict=True)), bound, archive, work, release.VERSION, release.BUILD
    )
    for name, source in expected.items():
        require(private_bytes(work / name) == source.encode(), "Staged helper differs from its reviewed source")
    feed, seal = commands(work, archive, bound, args.identity, args.notary_profile)
    require(stored["feed"] == feed and stored["seal"] == seal, "Private command or signing input changed")
    command = seal if args.phase == "seal" else feed
    if args.phase == "refresh-feed":
        command = [*feed, "--resume-feed"]
    subprocess.run(command, check=True)
    return {"phase": args.phase, "scope": stored["scope"], "qualificationGranted": False}


def candidate_archive(candidate, release):
    subject = release.qualification_subject(candidate)
    pkg = json.loads((candidate / "package-verification.json").read_bytes())
    name = f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip"
    zip_path = candidate / name
    pinned = pkg["artifacts"][name]
    require(
        zip_path.resolve() == zip_path
        and zip_path.stat().st_size == pinned["byteCount"]
        and release.sha(zip_path) == pinned["sha256"],
        "R4 ZIP differs from the notarized candidate",
    )
    app = candidate / "Nearpane.app"
    release.cmd("xcrun", "stapler", "validate", app)
    release.cmd("/usr/sbin/spctl", "--assess", "--type", "execute", app)
    importlib.import_module("prepare-update-appcast").verify_host_archive(zip_path, app)
    return subject, pkg, zip_path, pinned


def plan(args, release):
    require(
        args.release_id > 0 and args.release_id != OLD_DRAFT and args.asset_id > 0,
        "Original or missing Draft identity",
    )
    candidate = args.candidate.resolve(strict=True)
    work = args.output.absolute()
    require(
        work == work.resolve()
        and work.parent == OWNER.resolve(strict=True)
        and not work.exists()
        and re.fullmatch("r4-sparkle-[A-Za-z0-9_-]{1,72}", work.name),
        "Use a new r4-sparkle-* directory directly under the enrolled private acceptance root",
    )
    subprocess.run(
        [sys.executable, "-B", __file__, "check-inputs", "--helpers", args.helpers],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    subject, pkg, zip_path, pinned = candidate_archive(candidate, release)
    name = zip_path.name
    tag = f"nearpane-engineering-r4-sparkle-{release.VERSION}-{release.BUILD}-{pkg['sourceRevision'][:12]}"
    bound = dict(
        release=args.release_id,
        asset=args.asset_id,
        tag=tag,
        source=pkg["sourceRevision"],
        name=name,
        size=pinned["byteCount"],
        sha=pinned["sha256"],
    )
    helpers = stage_sources(
        originals(args.helpers.resolve(strict=True)), bound, zip_path, work, release.VERSION, release.BUILD
    )
    feed, seal = commands(work, zip_path, bound, args.identity, args.notary_profile)
    proof = {
        "scope": "PRIVATE_SPARKLE_FIXTURE_ONLY",
        "qualificationGranted": False,
        "preparedLowerBuild": 100,
        "bound": bound,
        "targetHostCDHash": subject["hostCDHash"],
        "originalHelpers": previous.PINS,
        "stagedHelpers": {n: hashlib.sha256(v.encode()).hexdigest() for n, v in helpers.items()},
        "feed": feed,
        "seal": seal,
    }
    work.mkdir(mode=0o700)
    for name, source in helpers.items():
        (work / name).write_text(source)
    (work / "plan.json").write_text(json.dumps(proof, sort_keys=True, indent=2) + "\n")
    return {
        "scope": proof["scope"],
        "requiredPrivateTag": tag,
        "plan": str(work / "plan.json"),
        "qualificationGranted": False,
    }


def measurement_binding(plan_path, candidate, release):
    from urllib.parse import urlsplit

    def signed_url(path):
        data = private_bytes(path).decode().strip()
        u = urlsplit(data)
        require(
            u.scheme == "https"
            and u.hostname == "release-assets.githubusercontent.com"
            and u.username is None
            and u.password is None
            and u.query
            and not u.fragment,
            "Expected the original expiring GitHub asset URL",
        )
        return hashlib.sha256(data.encode()).hexdigest()

    work = plan_path.parent
    require(
        work.resolve(strict=True) == work
        and work.parent == OWNER.resolve(strict=True)
        and plan_path.name == "plan.json",
        "Wrong private measurement plan",
    )
    plan = json.loads(private_bytes(plan_path))
    bound = plan["bound"]
    low = json.loads(private_bytes(work / "engineering-baseline.json"))
    ready = json.loads(private_bytes(work / "feed/private-feed-ready.json"))
    real = json.loads((candidate / "package-verification.json").read_bytes())
    name = f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip"
    expected = real["artifacts"][name]
    require(
        plan["scope"] == "PRIVATE_SPARKLE_FIXTURE_ONLY"
        and plan["originalHelpers"] == previous.PINS
        and plan["qualificationGranted"] is False
        and bound["release"] != OLD_DRAFT
        and bound["tag"]
        == f"nearpane-engineering-r4-sparkle-{release.VERSION}-{release.BUILD}-{real['sourceRevision'][:12]}"
        and bound["source"] == ready["sourceRevision"] == real["sourceRevision"]
        and bound["name"] == name
        and bound["size"] == ready["targetBytes"] == expected["byteCount"]
        and bound["sha"] == ready["targetSHA256"] == expected["sha256"] == release.sha(candidate / name)
        and bound["release"] == ready["releaseID"]
        and bound["asset"] == ready["targetAssetID"]
        and ready["repository"] == "haohongfei2001-png/nearpane"
        and ready["targetStillDraft"] is True
        and ready["targetHTTPSReadback"] == ready["feedHTTPSReadback"] == "PASS_EXACT_BYTES"
        and ready["feedSHA256"] == release.sha(work / "feed/signed-feed/appcast.xml")
        and low["scope"] == "PRIVATE_ENGINEERING_R4_SPARKLE"
        and low["targetSource"] == bound["source"]
        and low["targetZIP"] == bound["sha"]
        and low["sourceRevision"] == "51e81b81f07c683ff26b2f68cb7abdf07932e38e"
        and low["build"] == 100
        and low["doNotPublish"] is True
        and low["notarization"] == "Accepted"
        and low["staple"] == "VALID"
        and low["gatekeeper"] == "ACCEPTED_NOTARIZED_DEVELOPER_ID",
        "Private target, prepared baseline or anonymous originals differ",
    )
    feed = signed_url(work / "feed/feed-url.txt")
    require(low["feedSHA256"] == feed, "Wrong signed engineering feed")
    return {
        "planSHA256": release.sha(plan_path),
        "source": bound["source"],
        "releaseID": bound["release"],
        "feedAssetID": ready["feedAssetID"],
        "targetAssetID": bound["asset"],
        "host": low["signedHostSHA256"],
        "tree": low["bundleTreeSHA256"],
        "feedURLSHA256": feed,
        "enclosureURLSHA256": signed_url(work / "feed/target-url.txt"),
        "feedSHA256": ready["feedSHA256"],
        "archiveSHA256": bound["sha"],
    }


def main():
    os.umask(0o077)
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="op", required=True)
    for op in ("check-inputs", "check-candidate", "stage", "run"):
        a = sub.add_parser(op)
        a.add_argument("--helpers", type=Path, default=OWNER)
        if op != "check-inputs":
            a.add_argument("--candidate", type=Path, required=True)
            a.add_argument("--candidate-source", type=Path, default=SCRIPTS.parent)
        if op in ("stage", "run"):
            a.add_argument("--identity", required=True)
            a.add_argument("--notary-profile", required=True)
        if op == "stage":
            a.add_argument("--output", type=Path, required=True)
            a.add_argument("--release-id", type=int, required=True)
            a.add_argument("--asset-id", type=int, required=True)
        if op == "run":
            a.add_argument("--phase", choices=("feed", "refresh-feed", "seal"), required=True)
            a.add_argument("--plan", type=Path, required=True)
    args = p.parse_args()
    if args.op == "check-inputs":
        result = inspect_inputs(args.helpers.resolve(strict=True))
    else:
        require(os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4", "Select the reviewed spaces-r4 candidate")
        from r4_install_upgrade import candidate_release_module

        candidate = args.candidate.resolve(strict=True)
        release = candidate_release_module(args.candidate_source, candidate)
        if args.op == "check-candidate":
            subject, pkg, archive, pinned = candidate_archive(candidate, release)
            result = {
                "scope": "INPUT_CHECK_ONLY",
                "source": pkg["sourceRevision"],
                "zip": archive.name,
                "hostCDHash": subject["hostCDHash"],
                **pinned,
            }
        else:
            result = (plan if args.op == "stage" else run_phase)(args, release)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
