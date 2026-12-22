#!/usr/bin/env python3
"""Stage PR 35's reviewed private Sparkle upgrade fixture for one frozen R4 ZIP."""

import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import importlib
import importlib.util
import inspect
import json
import os
import plistlib
import re
import shutil
import signal
import stat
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
POLICY = "Sources/NearpaneCore/ApplicationUpdatePolicy.swift"


def originals(directory):
    result = {}
    for name, digest in previous.PINS.items():
        path = directory / name
        require(path.is_file() and path.resolve() == path, "Redirected private helper: " + name)
        data = path.read_bytes()
        require(hashlib.sha256(data).hexdigest() == digest, "Reviewed helper differs: " + name)
        result[name] = data
    return result


def baseline_helpers(directory, source, revision):
    originals(directory)
    # Reuse the reviewed atomic source restoration and private command logging;
    # none of the historical main(), build100 recovery, or old App paths run.
    loader = importlib.util.spec_from_file_location("private_upgrade_utilities", directory / LOW)
    low = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(low)
    low.SOURCE, low.SOURCE_SHA, low.PATCH_PATHS = source, revision, (POLICY,)
    for key in ("NEARPANE_RUN_ID", "NEARPANE_PUBLIC_PRESET", "NEARPANE_FOUNDATION_ONLY",
                "NEARPANE_P0_DIAGNOSTIC_PUBLIC_KEY", "NEARPANE_ENGINE_ARCHIVE"):
        low.ENV.pop(key, None)
    low.pin_existing_resolution_lock(source)
    low.source_guard(source, {})
    return low


def fixture_policy(predecessor):
    require(type(predecessor.get("build")) is int and predecessor["build"] > 0
            and re.fullmatch(r"[a-f0-9]{40}", predecessor.get("source", "")), "Invalid predecessor policy binding")
    return f'''public static let feedURL: String = {{
        guard Bundle.main.object(forInfoDictionaryKey: "NearpaneEngineeringFixture") as? Bool == true,
              Bundle.main.object(forInfoDictionaryKey: "NearpaneEngineeringParentSourceRevision") as? String == "{predecessor['source']}",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "{predecessor['build']}",
              let value = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              ApplicationUpdatePolicy.isSecureUpdateURL(URL(string: value)) else {{ return "" }}
        return value
    }}()'''.encode()


def publication_verifier():
    # Observer tools may advance after the product freeze. Keep the current
    # publication API separate from the candidate's original packager module.
    loader = importlib.util.spec_from_file_location("private_update_publication", SCRIPTS / "r4_release_versions.py")
    module = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(module)
    return module


def inspect_inputs(directory, source, app, archive, release=None):
    from r4_install_upgrade import signed_app
    release = release or importlib.import_module("public-release")
    source, app, archive = (path.resolve(strict=True) for path in (source, app, archive))
    require(source != SCRIPTS.parent and source.stat().st_uid == os.getuid(),
            "Use a separate, owned checkout of the published predecessor")
    versions = publication_verifier()
    heads, read = versions.manifests(SCRIPTS.parent, [])
    main = heads["refs/heads/main"]
    manifest = json.loads(read(main, "website/release.json"))
    publication = versions.published_predecessor(SCRIPTS.parent, manifest,
                        read(main, "website/updates/nearpane/appcast.xml"))
    subject = signed_app(app, release)
    require((subject["version"], subject["build"], subject["source"]) ==
            (publication["version"], publication["build"], publication["sourceRevision"])
            and subject["build"] < release.BUILD, "The baseline is not the actual published predecessor")
    asset = publication["assets"].get(archive.name)
    require(archive.name == f"Nearpane-{subject['version']}-{subject['build']}-arm64.zip"
            and asset and release.sha(archive) == asset["sha256"] and archive.stat().st_size == asset["byteCount"],
            "The original published predecessor ZIP changed")
    importlib.import_module("prepare-update-appcast").verify_host_archive(archive, app)
    low = baseline_helpers(directory, source, subject["source"])
    lock = source / "Package.resolved"
    return {"scope": "INPUT_CHECK_ONLY", "predecessor": subject,
            "officialTreeSHA256": release.inventory_digest(app), "publication": publication,
            "packageResolvedSHA256": low.sha(lock) if lock.is_file() else None,
            "inputs": {"source": str(source), "app": str(app), "archive": str(archive)}}


def checked_baseline(directory, prepared, release):
    require(prepared.resolve(strict=True) == prepared and prepared.is_dir()
            and prepared.stat().st_uid == os.getuid() and not prepared.stat().st_mode & 0o077,
            "Invalid private prepared baseline directory")
    record = json.loads(private_bytes(prepared / "prepared-baseline.json"))
    inputs = record["official"]["inputs"]
    current = inspect_inputs(directory, *(Path(inputs[key]) for key in ("source", "app", "archive")), release)
    require(current == record["official"] and record.get("phase") == "PREPARED_UNSIGNED"
            and record.get("doNotLaunch") is True and record.get("notAReleaseCandidate") is True
            and record.get("sourceRevision") == current["predecessor"]["source"]
            and record.get("fixturePolicySHA256") == hashlib.sha256(fixture_policy(current["predecessor"])).hexdigest(),
            "Prepared predecessor binding changed")
    app = prepared / "prepared/Nearpane.app"
    require(release.sha(prepared / "compiled-NearpaneHost") == record["compiledHostSHA256"]
            and release.sha(app / "Contents/MacOS/NearpaneHost") == record["preparedHostSHA256"]
            and release.inventory_digest(app) == record["preparedAppTreeSHA256"]
            and record.get("packageResolvedSHA256") == current["packageResolvedSHA256"],
            "The immutable prepared engineering App changed")
    info, prior = release.info(app), current["predecessor"]
    require((info.get("CFBundleIdentifier"), info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"),
             info.get("NearpaneSourceRevision"), info.get("NearpaneEngineeringParentSourceRevision")) ==
            (prior["id"], prior["version"], str(prior["build"]), prior["source"], prior["source"])
            and info.get("NearpaneEngineeringFixture") is True and info.get("SUFeedURL") == ""
            and info.get("NearpaneSourceState") == "engineering-private-update",
            "Prepared App is not this feed-unbound engineering predecessor")
    restored = json.loads(private_bytes(prepared / "source-restoration.json"))
    require(restored.get("restored") is True and restored.get("sourceRevision") == record["sourceRevision"]
            and not restored.get("conflictsPreserved")
            and restored.get("originalSHA256", {}).get(POLICY) == release.sha(Path(inputs["source"]) / POLICY),
            "Predecessor source restoration is unconfirmed")
    verify_baseline_resources(release, app, Path(inputs["app"]))
    return record


@contextmanager
def source_lock(source):
    # Lock the owned checkout directory itself, without adding source files.
    descriptor = os.open(source, os.O_RDONLY)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(descriptor)


def prepare_baseline(args, release):
    official = inspect_inputs(args.helpers, args.predecessor_source, args.predecessor_app, args.predecessor_zip, release)
    source = Path(official["inputs"]["source"])
    donor = Path(official["inputs"]["app"])
    run = args.output.absolute()
    require(run == run.resolve() and not run.exists() and run.parent.is_dir()
            and run.parent.stat().st_uid == os.getuid() and not run.parent.stat().st_mode & 0o077,
            "Use a fresh directory under an owned private output parent")
    if not args.execute:
        return {**official, "compiledBuild": official["predecessor"]["build"], "destination": str(run), "appLaunches": 0}
    require(sys.platform == "darwin", "Engineering Host preparation requires macOS")
    with source_lock(source):
        return compile_baseline(args, release, official, run)


def compile_baseline(args, release, official, run):
    source, donor = (Path(official["inputs"][key]) for key in ("source", "app"))
    run.mkdir(mode=0o700)
    low = baseline_helpers(args.helpers, source, official["predecessor"]["source"])
    low.PRIVATE_RUN = run
    source.chmod(0o700)
    # Keep the existing source's reviewed native/dependency preparation. The
    # input lock is pinned after resolution, before the sole policy patch.
    engine_output = low.command(["bash", "scripts/build-window-engine.sh"], "engine-build", cwd=source, log=True)
    engine = Path(engine_output.strip().splitlines()[-1]).resolve(strict=True)
    require(source in engine.parents and engine.name == "libnearpane_window_engine.a"
            and engine.parent.name == low.sha(engine), "Unbound predecessor engine archive")
    low.ENV["NEARPANE_ENGINE_ARCHIVE"] = str(engine)
    for script in ("prepare-domains.py", "prepare-update-runtime.py"):
        low.command([sys.executable, "-B", source / "scripts" / script], script, cwd=source, log=True)
    common = ["--disable-sandbox", "--scratch-path", source / ".build/app-native",
              "--cache-path", source / ".build/cache", "--config-path", source / ".build/config",
              "--security-path", source / ".build/security"]
    low.command(["xcrun", "swift", "package", *common, "resolve"], "resolve-inputs", cwd=source, log=True)
    low.pin_existing_resolution_lock(source)
    low.source_guard(source, {})
    official = inspect_inputs(args.helpers, source, donor, Path(official["inputs"]["archive"]), release)
    original = {POLICY: (source / POLICY).read_bytes()}
    modes = {POLICY: stat.S_IMODE((source / POLICY).stat().st_mode)}
    marker = b'public static let feedURL = "https://nearpane.com/updates/nearpane/appcast.xml"'
    policy = fixture_policy(official["predecessor"])
    require(original[POLICY].count(marker) == 1, "Expected the predecessor's sole fixed update policy")
    patched = {POLICY: original[POLICY].replace(marker, policy, 1)}
    (run / "source-original-0").write_bytes(original[POLICY])
    low.write_json(run / "engineering-source.json", {"official": official,
        "fixturePolicySHA256": hashlib.sha256(policy).hexdigest(), "engineArchiveSHA256": low.sha(engine),
        "originalSHA256": hashlib.sha256(original[POLICY]).hexdigest(),
        "patchedSHA256": hashlib.sha256(patched[POLICY]).hexdigest()})
    handlers = {sig: signal.signal(sig, low.interrupted) for sig in (signal.SIGINT, signal.SIGTERM)}
    try:
        low.atomic_source_write(source / POLICY, patched[POLICY], original[POLICY], 0o600)
        low.source_guard(source, patched)
        build = ["xcrun", "swift", "build", "--build-system", "native", "--manifest-cache", "none",
                 "--disable-build-manifest-caching", "--force-resolved-versions", "--product", "NearpaneHost",
                 "-c", "release", *common]
        low.command(build, "host-build", cwd=source, log=True)
        low.source_guard(source, patched)
        binary_dir = low.native_binary_directory(low.command([*build, "--show-bin-path"], "host-bin-path", cwd=source), source)
        compiled = run / "compiled-NearpaneHost"
        shutil.copy2(binary_dir / "NearpaneHost", compiled)
        require(low.sha(compiled) != official["predecessor"]["host"] and b"NearpaneEngineeringFixture" in compiled.read_bytes(),
                "Engineering Host was not compiled with the bounded predecessor policy")
        low.command(["codesign", "--verify", "--strict", compiled], "compiled-host-signature", log=True)
    finally:
        try:
            low.restore_source(source, original, patched, modes, run)
        finally:
            for sig, handler in handlers.items():
                signal.signal(sig, handler)
    require(inspect_inputs(args.helpers, source, donor, Path(official["inputs"]["archive"]), release) == official,
            "Official predecessor or resolution lock changed during compilation")
    app = run / "prepared/Nearpane.app"
    app.parent.mkdir(mode=0o700)
    low.command(["ditto", donor, app], "copy-official-resources", log=True)
    host = app / "Contents/MacOS/NearpaneHost"
    shutil.copy2(compiled, host)
    load = low.command(["otool", "-l", host], "compiled-runpaths")
    paths = set(re.findall(r"cmd LC_RPATH\s+cmdsize \d+\s+path (.+?) \(offset", load))
    require("@executable_path/../Frameworks" in paths, "Engineering Host lacks its embedded Sparkle runpath")
    extra = paths - {"@executable_path/../Frameworks", "/usr/lib/swift"}
    if extra:
        low.command(["install_name_tool", *[v for p in sorted(extra) for v in ("-delete_rpath", p)], host],
                    "remove-development-runpaths", log=True)
    info = release.info(app)
    info.update(CFBundleName="Nearpane Update Test", CFBundleDisplayName="Nearpane Update Test",
                SUFeedURL="", NearpaneSourceState="engineering-private-update", NearpaneEngineeringFixture=True,
                NearpaneEngineeringPurpose="Private automatic-update baseline; never publish",
                NearpaneEngineeringParentSourceRevision=official["predecessor"]["source"])
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
    low.command(["codesign", "--remove-signature", app], "prepare-unsigned-host", log=True)
    verify_baseline_resources(release, app, donor)
    record = {"phase": "PREPARED_UNSIGNED", "notAReleaseCandidate": True, "doNotLaunch": True,
              "sourceRevision": official["predecessor"]["source"], "official": official,
              "packageResolvedSHA256": official["packageResolvedSHA256"],
              "fixturePolicySHA256": hashlib.sha256(policy).hexdigest(), "compiledHostSHA256": low.sha(compiled),
              "preparedHostSHA256": low.sha(host), "preparedAppTreeSHA256": release.inventory_digest(app),
              "feedBound": False, "appLaunches": 0}
    low.write_json(run / "prepared-baseline.json", record)
    return record


def verify_baseline_resources(release, app, donor):
    for relative in ("Contents/Resources", "Contents/Frameworks", "Contents/Helpers"):
        require(release.file_inventory(app / relative) == release.file_inventory(donor / relative),
                "Engineering preparation changed the official predecessor's resources: " + relative)


def seal_baseline(work, plan, baseline, prepared, args, release):
    prior = prepared["official"]["predecessor"]
    source, donor = (Path(prepared["official"]["inputs"][key]) for key in ("source", "app"))
    low = baseline_helpers(args.helpers, source, prior["source"])
    feed = low.private_feed(work / "feed/feed-url.txt", work)
    verify_seal_input(work, plan["bound"], feed)
    seal_run = work / ("seal-" + os.urandom(6).hex())
    seal_run.mkdir(mode=0o700)
    low.PRIVATE_RUN = seal_run
    feed_digest = hashlib.sha256(feed.encode()).hexdigest()
    low.write_json(work / "current-seal.json", {"directory": str(seal_run), "feedSHA256": feed_digest})
    app = seal_run / "Nearpane.app"
    low.command(["ditto", baseline / "prepared/Nearpane.app", app], "copy-prepared-app", log=True)
    info = release.info(app)
    info["SUFeedURL"] = feed
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
    seal, distribution = release.signer(args.identity)
    require(distribution, "The engineering predecessor still requires the original Developer ID team")
    seal(app, prior["id"], release.PUBLIC_ENTITLEMENTS)
    release.bundle_signature(app, prior["id"], distribution=True)
    release.signed_binary_inventory(app, distribution=True)
    require(release.signing.gate.entitlements(app) == release.PUBLIC_ENTITLEMENTS, "Engineering Host entitlements differ")
    for first, second in ((donor, app), (app, donor)):
        requirement = release.signing.gate.designated_requirement(first)
        low.command(["codesign", "--verify", "--strict", "-R=" + requirement, second], "upgrade-signing-continuity")
    verify_baseline_resources(release, app, donor)
    submitted = seal_run / f"Nearpane-Engineering-{prior['build']}.pre-staple.zip"
    low.command(["ditto", "-c", "-k", "--keepParent", "--sequesterRsrc", app, submitted], "archive-for-notary", log=True)
    receipt = json.loads(low.command(["xcrun", "notarytool", "submit", submitted, "--keychain-profile",
                                     args.notary_profile, "--wait", "--output-format", "json"], "app-notary", log=True))
    receipt["archiveSHA256"] = low.sha(submitted)
    low.write_json(seal_run / "app-notary.json", receipt)
    require(receipt.get("status") == "Accepted", "Engineering predecessor notarization was not Accepted")
    low.command(["xcrun", "stapler", "staple", app], "app-staple", log=True)
    low.command(["xcrun", "stapler", "validate", app], "app-staple-validate", log=True)
    gate = low.command(["/usr/sbin/spctl", "--assess", "--type", "execute", "--verbose=4", app], "app-gatekeeper", log=True)
    require("accepted" in gate and "Notarized Developer ID" in gate, "Engineering predecessor did not pass Gatekeeper")
    release.bundle_signature(app, prior["id"], distribution=True)
    archive = seal_run / f"Nearpane-Engineering-{prior['build']}.stapled.zip"
    low.command(["ditto", "-c", "-k", "--keepParent", "--sequesterRsrc", app, archive], "archive-stapled-app", log=True)
    require(checked_baseline(args.helpers, baseline, release) == prepared, "Prepared or official predecessor changed while sealing")
    result = {"scope": "PRIVATE_ENGINEERING_R4_SPARKLE", "notAReleaseCandidate": True, "doNotPublish": True,
              "targetSource": plan["bound"]["source"], "targetZIP": plan["bound"]["sha"], "predecessor": prior,
              "baselinePreparedSHA256": plan["baselinePreparedSHA256"], "sourceRevision": prior["source"],
              "packageResolvedSHA256": prepared["packageResolvedSHA256"], "feedBoundInSignedInfoOnly": True,
              "app": str(app), "version": prior["version"], "build": prior["build"], "bundleIdentifier": prior["id"],
              "compiledHostSHA256": prepared["compiledHostSHA256"], "signedHostSHA256": low.sha(app / "Contents/MacOS/NearpaneHost"),
              "bundleTreeSHA256": release.inventory_digest(app), "catalogSHA256": low.sha(app / "Contents/Resources/OfficialModules.json"),
              "feedSHA256": feed_digest, "notarization": "Accepted", "notaryID": receipt["id"],
              "staple": "VALID", "gatekeeper": "ACCEPTED_NOTARIZED_DEVELOPER_ID", "archive": str(archive),
              "archiveSHA256": low.sha(archive), "productionOutputUnchanged": True, "appLaunches": 0, "updateAcceptance": "NOT_RUN"}
    low.write_json(seal_run / "engineering-baseline.json", result)
    low.write_json(work / "engineering-baseline.json", result)
    return result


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


def stage_sources(raw, bound, archive, work, version, build, tools, tools_archive):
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
        for old, new in (("sparkle-tools-2.10.1/bin", tools), ("Sparkle-2.10.1.tar.xz", tools_archive)):
            result[name] = once(result[name], f'Path("/private/tmp/nearpane-auto-update-20261129/{old}")',
                                f"Path({str(new)!r})")
    driver = result[DRIVER]
    driver = once(driver, 'Path("/private/tmp/nearpane-auto-update-20261129/acceptance").resolve(strict=True)',
                  f"Path({str(work)!r}).resolve(strict=True)")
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
    for name, source in result.items():
        compile(source, name, "exec")
    return result


def commands(work, zip_path, bound, identity, notary_profile, helpers=OWNER, candidate_source=SCRIPTS.parent):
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
        str(Path(__file__).resolve()),
        "run", "--phase", "seal", "--plan", str(work / "plan.json"),
        "--helpers", str(helpers), "--candidate", str(zip_path.parent),
        "--candidate-source", str(candidate_source),
        "--identity",
        identity,
        "--notary-profile",
        notary_profile,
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
        and work.resolve(strict=True) == work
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
    baseline = Path(stored["baseline"])
    prepared = checked_baseline(args.helpers, baseline, release)
    require(release.sha(baseline / "prepared-baseline.json") == stored["baselinePreparedSHA256"]
            and prepared["official"]["predecessor"] == stored["predecessor"], "Prepared predecessor changed after staging")
    from r4_install_upgrade import verify_published_predecessor
    verify_published_predecessor(stored["predecessor"], pkg)
    expected = stage_sources(
        originals(args.helpers.resolve(strict=True)), bound, archive, work, release.VERSION, release.BUILD,
        Path(stored["sparkleTools"]["bin"]), Path(stored["sparkleTools"]["archive"])
    )
    for name, source in expected.items():
        require(private_bytes(work / name) == source.encode(), "Staged helper differs from its reviewed source")
    feed, seal = commands(work, archive, bound, args.identity, args.notary_profile, args.helpers, args.candidate_source)
    require(stored["feed"] == feed and stored["seal"] == seal, "Private command or signing input changed")
    if args.phase == "seal":
        return seal_baseline(work, stored, baseline, prepared, args, release)
    command = feed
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
        and work.parent.is_dir() and work.parent.stat().st_uid == os.getuid()
        and not work.parent.stat().st_mode & 0o077
        and not work.exists()
        and re.fullmatch("r4-sparkle-[A-Za-z0-9_-]{1,72}", work.name),
        "Use a new r4-sparkle-* directory under an owned private output parent",
    )
    baseline = args.baseline.absolute()
    prepared = checked_baseline(args.helpers, baseline, release)
    subject, pkg, zip_path, pinned = candidate_archive(candidate, release)
    from r4_install_upgrade import verify_published_predecessor
    verify_published_predecessor(prepared["official"]["predecessor"], pkg)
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
        originals(args.helpers.resolve(strict=True)), bound, zip_path, work, release.VERSION, release.BUILD,
        args.tools.resolve(strict=True), args.tools_archive.resolve(strict=True)
    )
    feed, seal = commands(work, zip_path, bound, args.identity, args.notary_profile, args.helpers, args.candidate_source)
    proof = {
        "scope": "PRIVATE_SPARKLE_FIXTURE_ONLY",
        "qualificationGranted": False,
        "preparedLowerBuild": prepared["official"]["predecessor"]["build"],
        "predecessor": prepared["official"]["predecessor"],
        "baseline": str(baseline),
        "baselinePreparedSHA256": release.sha(baseline / "prepared-baseline.json"),
        "bound": bound,
        "targetHostCDHash": subject["hostCDHash"],
        "originalHelpers": previous.PINS,
        "sparkleTools": {"bin": str(args.tools.resolve(strict=True)), "archive": str(args.tools_archive.resolve(strict=True))},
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
        and work.stat().st_uid == os.getuid() and not work.stat().st_mode & 0o077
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
        and low["predecessor"] == plan["predecessor"]
        and (low["version"], low["build"], low["sourceRevision"], low["catalogSHA256"]) ==
            tuple(plan["predecessor"][key] for key in ("version", "build", "source", "catalogSHA256"))
        and low["build"] == plan["preparedLowerBuild"]
        and low["baselinePreparedSHA256"] == plan["baselinePreparedSHA256"] ==
            release.sha(Path(plan["baseline"]) / "prepared-baseline.json")
        and low["doNotPublish"] is True
        and low["notarization"] == "Accepted"
        and low["staple"] == "VALID"
        and low["gatekeeper"] == "ACCEPTED_NOTARIZED_DEVELOPER_ID",
        "Private target, prepared baseline or anonymous originals differ",
    )
    from r4_install_upgrade import verify_published_predecessor
    verify_published_predecessor(plan["predecessor"], real)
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
        "predecessor": plan["predecessor"],
        "feedURLSHA256": feed,
        "enclosureURLSHA256": signed_url(work / "feed/target-url.txt"),
        "feedSHA256": ready["feedSHA256"],
        "archiveSHA256": bound["sha"],
    }


def main():
    os.umask(0o077)
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="op", required=True)
    for op in ("check-inputs", "prepare-baseline", "check-candidate", "stage", "run"):
        a = sub.add_parser(op)
        a.add_argument("--helpers", type=Path, default=OWNER)
        if op in ("check-inputs", "prepare-baseline"):
            for name in ("source", "app", "zip"):
                a.add_argument("--predecessor-" + name, type=Path, required=True)
        else:
            a.add_argument("--candidate", type=Path, required=True)
            a.add_argument("--candidate-source", type=Path, default=SCRIPTS.parent)
        if op in ("stage", "run"):
            a.add_argument("--identity", required=True)
            a.add_argument("--notary-profile", required=True)
        if op == "stage":
            a.add_argument("--baseline", type=Path, required=True)
            a.add_argument("--tools", type=Path, required=True, help="Original Sparkle sign_update/generate_keys directory")
            a.add_argument("--tools-archive", type=Path, required=True, help="Original pinned Sparkle tools tar.xz")
            a.add_argument("--output", type=Path, required=True)
            a.add_argument("--release-id", type=int, required=True)
            a.add_argument("--asset-id", type=int, required=True)
        if op == "run":
            a.add_argument("--phase", choices=("feed", "refresh-feed", "seal"), required=True)
            a.add_argument("--plan", type=Path, required=True)
        if op == "prepare-baseline":
            a.add_argument("--output", type=Path, required=True)
            a.add_argument("--execute", action="store_true", help="Compile the isolated predecessor Host; never install or launch it")
    args = p.parse_args()
    require(os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4", "Select the reviewed spaces-r4 candidate")
    if args.op != "check-candidate":
        args.helpers = args.helpers.resolve(strict=True)
    if args.op in ("check-inputs", "prepare-baseline"):
        release = importlib.import_module("public-release")
        if args.op == "check-inputs":
            result = inspect_inputs(args.helpers, args.predecessor_source, args.predecessor_app, args.predecessor_zip, release)
        else:
            result = prepare_baseline(args, release)
    else:
        from r4_install_upgrade import candidate_release_module

        candidate = args.candidate.resolve(strict=True)
        args.candidate_source = args.candidate_source.resolve(strict=True)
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
