#!/usr/bin/env python3
"""Exercise two unmodified signed packages through Sparkle on one disposable hosted Mac.

The signed production feed and official Release are never edited. Only this
fresh runner temporarily maps the production hostname to a loopback HTTPS
fixture, with its own short-lived test CA. No private signing material travels
to CI. The existing distribution, quarantine, and signing gates remain intact.
"""
import argparse
import hashlib
import http.server
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import socket
import ssl
import subprocess
import sys
import time
import threading
import urllib.parse
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("install_smoke", HERE / "public-000-install-smoke.py")
install = importlib.util.module_from_spec(spec)
spec.loader.exec_module(install)
require, digest = install.require, install.digest
REPO = install.REPOSITORY
HOSTNAME = "nearpane.com"
FEED_PATH = "/updates/nearpane/appcast.xml"
# Public Release asset IDs, never engineering draft assets. The 139 ZIP
# matches all three signed 136→139 runs linked from docs/release/0.0.18/VERIFIED.md.
BASELINES = {
    # Private predecessor; never a publication or public feed baseline.
    "149": ("0.0.24", "8e35a531e7350c5a245805aee658fcee8a22130c", 977055408, 189495407,
            "b63141baa7eb4ad090d80f2ab2bc1132a19696e07c64ff18d844af20ea800a9d",
            "552c15a6edb71f870a74e541c532b1a09afcf0257cd2d266d3dde94135e6eea4"),
    "136": ("0.0.15", "d80275188a53067c27cdc23252908cd3d6a4cab9", 896151061, 26970736,
            "009daa09859ecd0a15dcf77dd9ffecba84decb5e54a4504a2fc38d610ed742a7",
            "f0e88b80ec15010c1f107c860127a3005b22dcd6a51a034297b838b1267ac106"),
    "139": ("0.0.18", "24bb441600b13345165098d745dd059327728ec6", 913491320, 26375008,
            "03bdb1653943d890a6736a118b539c445172b359437a79e9cd79c3364c173ac4",
            "d6967c92302d75c62a82d6de4661bf06ba26f8a69f4a8ee193c108d5e08516c7"),
    "140": ("0.0.19", "cfe150f996fa2b2c7f73873bdcc29502a4ce1209", 919661295, 146012671,
            "ef4593405817bb19b4b01d72c72da862cd69625a807037c61065c928260d0378",
            "64f70ba78823517065d6f3ed97d7809de951da4dc88b1fc14aed93fbccaf79fd"),
    # Public 141 ZIP, checked against docs/release/0.0.20/PUBLICATION.json.
    "141": ("0.0.20", "8d70b9f5cd4596e24b132b10025a7959ce36a592", 924955888, 138173464,
            "c957635dbfa1cc504e19170f26bee8aa19c869947cd40f5caf36aef90708880a",
            "6e5620598c13668a14a1747ac3abd876ae0ad3004fad76e7486ab040afab876f"),
    # Published predecessor, verified against both 0.0.21 release receipts.
    "143": ("0.0.21", "5ecb8d326ba75dd38e5a5fded5836beb21ffce99", 945202525, 188659628,
            "e203d4567fa60b995e755904d22983aa5cf3ac2d8381384eb2a3c37c89880781",
            "ee3bffd0f506dca1d6a667a63546cbb5938f4eaaba93353f6255aff4b3acc9e0"),
    "145": ("0.0.22", "c4e072a1e3e29460c840c0157d0ecb43e63fedf4", 951216203, 189239673,
            "afa1095f760efc50a72c44b668ab2d7ae3e59ef8440999d1beffac07b80f2b49",
            "0a142c9e407673542bb1d398b6448931dad04896a6bd89f954530bea69dacd72"),
    "147": ("0.0.23", "f4367346a46922f7f3a110ff86d48797f13732e1", 957346258, 189694149,
            "877ccd8581ffbe1488ff7a8aabb956add12956199b94370eb3538070196aa823",
            "c622fd91a59608b53370b7394976c0f3690e0e011e6418c946c3034354e5d35f"),
}
# The predecessor is a frozen public release. Bind the target independently
# to the expected product revision, checked-in product identity and two caller-
# pinned asset IDs/digests. The verifier revision is recorded separately.
# Never infer the target from "latest".
TARGET_VERSION, TARGET_BUILD = install.VERSION, install.BUILD
TARGET_NAME = f"Nearpane-{TARGET_VERSION}-{TARGET_BUILD}-arm64.zip"


def preserved_choices(before, after, source, target):
    # A fresh registered module is added on the next save. A read-only
    # restart may still have the exact predecessor list on disk.
    # A missing location in an old document means board, never a user menu choice.
    for choices in (before, after):
        if not all(set(i) - {"inStatusMenu"} == {"enabled", "id", "pinned"} and
                   type(i.get("inStatusMenu", False)) is bool and type(i["id"]) is str
                   and type(i["enabled"]) is bool and type(i["pinned"]) is bool for i in choices):
            return False
        if len({i["id"] for i in choices}) != len(choices):
            return False
    before = [{"inStatusMenu": False, **i} for i in before]
    after = [{"inStatusMenu": False, **i} for i in after]
    if after == before:
        return True
    if not (int(source) < 145 <= int(target)):
        return False
    space = install.SPACE_MANAGEMENT
    added = [item for item in after if item["id"] == space]
    return (not any(item["id"] == space for item in before)
            and len(added) == 1 and added[0].get("enabled") is False
            and added[0].get("pinned") is False and not added[0]["inStatusMenu"]
            and [item for item in after if item["id"] != space] == before)


def select_baseline(build):
    """Select once before starting the isolated process or preparing its private feed."""
    global BASE_BUILD, BASE_VERSION, BASE_SOURCE, BASE_ASSET, BASE_BYTES, BASE_SHA, BASE_EXE
    global BASE_TAG, BASE_NAME, FEED_NAME, MARKER
    require(build in BASELINES, "Unknown signed predecessor")
    BASE_VERSION, BASE_SOURCE, BASE_ASSET, BASE_BYTES, BASE_SHA, BASE_EXE = BASELINES[build]
    BASE_BUILD = build
    BASE_TAG = f"nearpane-v{BASE_VERSION}"
    BASE_NAME = f"Nearpane-{BASE_VERSION}-{BASE_BUILD}-arm64.zip"
    FEED_NAME = f"private-upgrade-{BASE_BUILD}-to-{TARGET_BUILD}-appcast.xml"
    MARKER = f"NP_PRIVATE_SIGNED_UPGRADE_{BASE_BUILD}_TO_{TARGET_BUILD}"


select_baseline("149")  # QA only. Both packages must remain unpublished drafts.


def target_path(source):
    require(re.fullmatch(r"[0-9a-f]{40}", source or ""), "Expected an exact candidate revision")
    return f"/updates/nearpane/qualification-{source[:7]}/{TARGET_NAME}"


def validate_target(args, revision):
    require(re.fullmatch(r"[0-9a-f]{40}", revision or "") and
            subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip() == revision,
            "Run the isolated upgrade check on its exact verifier revision")
    require(int(TARGET_BUILD) > int(BASE_BUILD), "The target must upgrade the public predecessor")
    # A verifier-only correction must not relabel or rebuild the frozen signed product.
    # prepare_assets binds this product revision to the draft, both pinned assets and App seal.
    target_path(args.expected_source)
    require(all(type(i) is int and i > 0 for i in (args.release_id, args.zip_asset_id, args.feed_asset_id))
            and args.zip_asset_id != args.feed_asset_id,
            "Pin one draft and two distinct assets")
    require(all(re.fullmatch(r"[0-9a-f]{64}", v or "") for v in (args.zip_sha256, args.feed_sha256))
            and args.zip_sha256 != args.feed_sha256, "Pin both exact SHA-256 digests")


NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
HOSTS = Path("/etc/hosts")
SYSTEM_KEYCHAIN = "/Library/Keychains/System.keychain"
TRANSFER_MODES = ("normal", "slow", "unavailable")


def transfer_mode(work):
    mode = json.loads((work / "transfer-mode.json").read_bytes())["mode"]
    require(mode in TRANSFER_MODES, "Unknown isolated transfer mode")
    return mode


class UpgradeRequestHandler(http.server.BaseHTTPRequestHandler):
    """Serve only the fixed feed/archive; faults change transport, never signed bytes."""
    fixture_work = None
    archive_path = None
    request_lock = threading.Lock()
    slow_chunk_bytes = 8 * 1024
    slow_chunk_seconds = .1
    slow_limit_seconds = 120

    def log_message(self, *_): pass
    def do_HEAD(self): self.respond(False)
    def do_GET(self): self.respond(True)

    def record(self, entry):
        with self.request_lock, (self.fixture_work / "requests.jsonl").open("a") as stream:
            stream.write(json.dumps(entry) + "\n")

    def respond(self, body):
        route = urllib.parse.urlsplit(self.path)
        path = route.path
        routes = {FEED_PATH: self.fixture_work / "appcast.xml",
                  self.archive_path: self.fixture_work / TARGET_NAME}
        item = routes.get(path)
        if self.headers.get("Host", "").split(":")[0] != HOSTNAME or item is None or route.query or route.fragment:
            self.send_error(404)
            return
        mode = transfer_mode(self.fixture_work) if path == self.archive_path else "normal"
        status = 503 if mode == "unavailable" else 200
        raw = b"Temporary isolated update transport failure\n" if status == 503 else item.read_bytes()
        entry = {"requestID": str(time.time_ns()), "path": path, "method": self.command,
                 "mode": mode, "status": status, "byteCount": 0, "expectedBytes": len(raw),
                 "sha256": hashlib.sha256(raw).hexdigest(), "complete": False,
                 "clientDisconnected": False, "at": install.now(), "event": "started"}
        self.record(entry)
        self.send_response(status)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Content-Type", "application/xml" if path == FEED_PATH else "application/octet-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            if body and mode == "slow":
                deadline = time.monotonic() + self.slow_limit_seconds
                for offset in range(0, len(raw), self.slow_chunk_bytes):
                    if time.monotonic() >= deadline:
                        entry["stoppedByFixture"] = "bounded_transport_timeout"
                        break
                    if transfer_mode(self.fixture_work) != mode:
                        entry["stoppedByFixture"] = "mode_changed"
                        break
                    chunk = raw[offset:offset + self.slow_chunk_bytes]
                    self.wfile.write(chunk)
                    self.wfile.flush()
                    entry["byteCount"] += len(chunk)
                    # Deliberately model a slow network so the real cancellation
                    # control is available; this is not a UI-readiness sleep.
                    time.sleep(self.slow_chunk_seconds)
            elif body:
                self.wfile.write(raw)
                self.wfile.flush()
                entry["byteCount"] = len(raw)
            entry["complete"] = not body or entry["byteCount"] == len(raw)
        except (BrokenPipeError, ConnectionResetError, ssl.SSLError) as error:
            entry["clientDisconnected"] = True
            entry["transportError"] = type(error).__name__
        finally:
            entry.update(event="finished", finishedAt=install.now())
            self.record(entry)


def hosted():
    require(sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("RUNNER_OS") == "macOS"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and os.environ.get("GITHUB_REPOSITORY") == REPO
            and os.environ.get("RUNNER_TEMP"), "Restricted to an ephemeral repository-owned GitHub-hosted macOS runner")
    require(not os.environ.get("CFFIXED_USER_HOME") and not any(k.startswith("NEARPANE_") for k in os.environ),
            "Refusing a fixture/home override")


def serve(work, source):
    # Root is used only to bind loopback port 443. Drop it before handling
    # requests. This path never serves arbitrary files, redirects, or queries.
    require(os.geteuid() == 0 and os.environ.get("SUDO_UID") and os.environ.get("SUDO_GID"),
            "HTTPS listener must be started by the disposable runner")
    uid, gid = int(os.environ["SUDO_UID"]), int(os.environ["SUDO_GID"])
    require(work.resolve() == work and work.stat().st_uid == uid and
            work.name == "private-https" and work.parent.name.startswith("nearpane-install-"),
            "Unexpected fixture directory")
    class Handler(UpgradeRequestHandler):
        fixture_work = work
        archive_path = target_path(source)

    class IPv6Server(http.server.ThreadingHTTPServer):
        address_family = socket.AF_INET6
        def server_bind(self):
            self.socket.setsockopt(socket.IPPROTO_IPV6,socket.IPV6_V6ONLY,1)
            super().server_bind()

    servers = [http.server.ThreadingHTTPServer(("127.0.0.1", 443), Handler),
               IPv6Server(("::1",443),Handler)]
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(work / "leaf.pem", work / "leaf.key")
    for server in servers:
        server.socket = context.wrap_socket(server.socket, server_side=True)
    os.setgroups([])
    os.setgid(gid)
    os.setuid(uid)
    (work / "server.pid").write_text(str(os.getpid()))
    threading.Thread(target=servers[1].serve_forever,kwargs={"poll_interval":.2},daemon=True).start()
    servers[0].serve_forever(poll_interval=.2)


def isolated_hosts(original):
    # Keep the runner's bytes intact, with one unambiguous address and name
    # per line. Never add an alias alongside a pre-existing production entry.
    require(not re.search(rb"(?im)^[^#\n]*\bnearpane\.com\b", original),
            "Runner already overrides the production hostname")
    return b"127.0.0.1\tnearpane.com\n::1\tnearpane.com\n" + original


class PrivateHTTPS:
    def __init__(self, smoke, feed, archive):
        self.smoke = smoke
        self.work = smoke.work / "private-https"
        self.work.mkdir(mode=0o700)
        shutil.copyfile(feed, self.work / "appcast.xml")
        shutil.copyfile(archive, self.work / TARGET_NAME)
        # The predecessor auto-downloads at first launch without a Cancel UI.
        # Let that background cycle fail promptly until the real preference is
        # changed; asserted recovery phases begin later with a manual download.
        self.set_transfer_mode("unavailable" if smoke.args.install_mode == "recovery" else "normal")
        self.original = HOSTS.read_bytes()
        self.replacement = isolated_hosts(self.original)
        self.trusted = False
        self.routed = False
        self.proc = None
        self.root_hash = None

    def command(self, label, *args, timeout=30):
        # Retain bounded step diagnostics. Never record TLS keys or auth tokens.
        try:
            result=self.smoke.run(label,list(args),timeout=timeout,required=False,log=False)
            evidence={"step":label,"exit":result.returncode,
                      "stderr":result.stderr.decode(errors="replace")[-1500:]}
            with (self.smoke.output/"fixture-steps.jsonl").open("a") as f:f.write(json.dumps(evidence)+"\n")
            require(result.returncode==0,label+" failed: "+evidence["stderr"][-500:])
            return result
        except subprocess.TimeoutExpired:
            with (self.smoke.output/"fixture-steps.jsonl").open("a") as f:f.write(json.dumps({"step":label,"timeout":timeout})+"\n")
            raise

    def __enter__(self):
        try:
            w = self.work
            config = w / "openssl.cnf"
            config.write_text("[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=Nearpane isolated qualification\n"
                              "[ca]\nbasicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n"
                              "[leaf]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\n"
                              "extendedKeyUsage=serverAuth\nsubjectAltName=DNS:nearpane.com\n")
            self.command("temporary_CA", "/usr/bin/openssl", "req", "-new", "-x509", "-newkey", "rsa:2048",
                         "-nodes", "-sha256", "-days", "1", "-config", config, "-extensions", "ca",
                         "-keyout", w/"root.key", "-out", w/"root.pem")
            self.command("temporary_leaf", "/usr/bin/openssl", "req", "-new", "-newkey", "rsa:2048",
                         "-nodes", "-sha256", "-subj", "/CN=nearpane.com", "-keyout", w/"leaf.key", "-out", w/"leaf.csr")
            self.command("temporary_leaf_sign", "/usr/bin/openssl", "x509", "-req", "-in", w/"leaf.csr",
                         "-CA", w/"root.pem", "-CAkey", w/"root.key", "-CAcreateserial", "-days", "1",
                         "-sha256", "-extfile", config, "-extensions", "leaf", "-out", w/"leaf.pem")
            for file in ("root.key", "leaf.key"): (w/file).chmod(0o600)
            self.root_hash = hashlib.sha1(ssl.PEM_cert_to_DER_cert((w/"root.pem").read_text())).hexdigest().upper()
            # Verify the ephemeral network boundary before adding any trust.
            route = w / "hosts.fixture"
            route.write_bytes(self.replacement)
            require(HOSTS.read_bytes() == self.original, "Hosts changed before isolated route setup")
            self.command("set_runner_only_route", "sudo", "-n", "/bin/cp", route, HOSTS)
            self.routed = True
            require(HOSTS.read_bytes()==self.replacement,"Runner hosts write did not take effect")
            self.command("flush_runner_DNS", "sudo", "-n", "/usr/bin/dscacheutil", "-flushcache")
            # macOS's DNS daemon retains a separate hosts/address cache. HUP
            # only the disposable runner's mDNSResponder; never the user's Mac.
            self.command("reload_runner_mDNS", "sudo", "-n", "/usr/bin/killall", "-HUP", "mDNSResponder")
            attempts=[]
            def loopback():
                try:
                    addresses={row[4][0] for row in socket.getaddrinfo(HOSTNAME,443,type=socket.SOCK_STREAM)}
                except socket.gaierror as err:
                    attempts.append({"resolverError":str(err)});return False
                attempts.append({"addresses":sorted(addresses)})
                self.smoke.write("fixture-DNS.json",{"attempts":attempts})
                return addresses and addresses <= {"127.0.0.1","::1"}
            until(loopback,15,"Runner hostname did not resolve exclusively to loopback after hosts and mDNS reload")
            self.command("trust_ephemeral_CA", "sudo", "-n", "/usr/bin/security", "add-trusted-cert", "-d", "-r", "trustRoot",
                         "-k", SYSTEM_KEYCHAIN, w/"root.pem")
            self.trusted = True
            self.command("verify_ephemeral_system_trust","/usr/bin/security","verify-cert","-c",w/"leaf.pem","-p","ssl","-s",HOSTNAME)
            env = {k:v for k,v in os.environ.items() if k not in ("GH_TOKEN","GITHUB_TOKEN")}
            with (w/"listener.log").open("w") as log:
                self.proc = subprocess.Popen(["sudo", "-n", sys.executable, str(Path(__file__).resolve()), "--serve", str(w), self.smoke.target_source],
                                             stdout=log, stderr=subprocess.STDOUT, env=env)
            until(lambda: (w/"server.pid").is_file() and self.proc.poll() is None, 15, "HTTPS listener did not start")
            response = self.command("check_fixture_system_TLS", "/usr/bin/curl", "--fail", "--silent", "--show-error", "--noproxy", "*",
                                    "--cacert",w/"root.pem","--max-time", "10", "https://" + HOSTNAME + FEED_PATH).stdout
            require(hashlib.sha256(response).hexdigest() == digest(w/"appcast.xml"),
                    "System TLS client did not read the exact local signed feed")
            self.smoke.receipt["checks"]["loopbackHTTPSAndSystemTrust"] = "PASS"
            self.smoke.save()
            return self
        except BaseException as original:
            self.smoke.receipt["fixtureSetupFailure"]=str(original)
            log=self.work/"listener.log"
            if log.exists():
                self.smoke.write("listener-startup.json",{"tail":log.read_text(errors="replace")[-2000:]})
            self.cleanup()
            raise

    def requests(self):
        p = self.work / "requests.jsonl"
        return [json.loads(line) for line in p.read_text().splitlines()] if p.exists() else []

    def set_transfer_mode(self, mode):
        require(mode in TRANSFER_MODES, "Unknown isolated transfer mode")
        pending = self.work / "transfer-mode.pending"
        pending.write_text(json.dumps({"mode": mode}) + "\n")
        pending.replace(self.work / "transfer-mode.json")

    def cleanup(self):
        errors = []
        try:
            if self.proc and self.proc.poll() is None:
                pidpath = self.work / "server.pid"
                if pidpath.exists():
                    pid = int(pidpath.read_text())
                    try: os.kill(pid, signal.SIGTERM)
                    except ProcessLookupError: pass
                try: self.proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.proc.terminate()
                    self.proc.wait(timeout=5)
        except Exception as e: errors.append("listener: "+str(e))
        try:
            if self.routed or HOSTS.read_bytes()==self.replacement:
                require(HOSTS.read_bytes() == self.replacement, "Unexpected runner hosts change; do not overwrite")
                backup = self.work / "hosts.original"
                backup.write_bytes(self.original)
                self.command("restore_runner_hosts", "sudo", "-n", "/bin/cp", backup, HOSTS)
                self.command("flush_restored_DNS", "sudo", "-n", "/usr/bin/dscacheutil", "-flushcache")
                self.command("reload_restored_mDNS", "sudo", "-n", "/usr/bin/killall", "-HUP", "mDNSResponder")
                require(HOSTS.read_bytes() == self.original, "Runner hosts restoration failed")
        except Exception as e: errors.append("routing: "+str(e))
        trust_revoked=None
        if self.trusted:
            try:
                # Removing trust-settings metadata with security -t or
                # remove-trusted-cert -d prompts/hangs on hosted macOS.
                # Remove the exact unique certificate, then independently
                # prove both absence and loss of effective server trust.
                self.command("remove_runner_CA_cert","sudo","-n","/usr/bin/security","delete-certificate","-Z",self.root_hash,SYSTEM_KEYCHAIN,timeout=10)
                found=self.smoke.run("find_runner_certificates",["/usr/bin/security","find-certificate","-a","-Z",SYSTEM_KEYCHAIN],
                                     timeout=10,required=False,log=False)
                require(found.returncode==0 and self.root_hash not in found.stdout.decode(errors="replace").upper(),
                        "Temporary trust certificate is still present or cannot be enumerated")
                verified=self.smoke.run("verify_revoked_runner_trust",["/usr/bin/security","verify-cert","-c",self.work/"leaf.pem","-p","ssl","-s",HOSTNAME],
                                        timeout=10,required=False,log=False)
                require(verified.returncode!=0,"Temporary leaf remains trusted after CA removal")
                trust_revoked=True
            except Exception as e:
                trust_revoked=False
                errors.append("effective-trust: "+str(e))
        self.smoke.receipt["fixtureCleanup"] = {"status":"PASS" if not errors else "FAIL","errors":errors,
                "originalHostsRestored": HOSTS.read_bytes()==self.original,
                "scope":"disposable runner only; no certificate or key in evidence",
                "effectiveTrustRevoked":trust_revoked,
                "trustMetadataScope":"Unique CA deleted; effective server trust independently rejected. Administrative trust metadata, if retained, is confined to the discarded runner."}
        self.smoke.write("fixture-http-requests.json", self.requests())
        self.smoke.save()
        # Private key bytes remain only under RUNNER_TEMP and are never uploaded.
        for name in ("root.key","leaf.key"):
            (self.work/name).unlink(missing_ok=True)
        return errors

    def __exit__(self, typ, value, tb):
        errors=self.cleanup()
        if errors and typ is None:
            raise ValueError("Isolated network fixture cleanup failed: "+"; ".join(errors))


def until(fn, seconds, reason):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = fn()
        if result: return result
        time.sleep(.3)
    raise install.Blocked(reason)


def inventory(root):
    rows={}
    for p in sorted(root.rglob("*")):
        k=p.relative_to(root).as_posix()
        if p.is_symlink():
            require(root.resolve() in p.resolve(strict=True).parents, "Bundle symlink leaves App")
            rows[k]={"symlink":os.readlink(p)}
        elif p.is_file():
            rows[k]={"sha256":digest(p),"byteCount":p.stat().st_size}
    return hashlib.sha256(json.dumps(rows, sort_keys=True,separators=(",",":")).encode()).hexdigest()


class Upgrade(install.Smoke):
    def __init__(self,args):
        install.VERSION,install.BUILD=BASE_VERSION,BASE_BUILD
        super().__init__(args)
        self.target_source=args.expected_source
        self.args.expected_source=BASE_SOURCE
        self.receipt.update(sourceRevision=self.target_source, scope=f"private signed {BASE_BUILD} to exact notarized draft {TARGET_BUILD} using real Sparkle; isolated runner-only HTTPS endpoint", status="RUNNING",
                            sourceBuild=int(BASE_BUILD),targetBuild=int(TARGET_BUILD),productionFeedChanged=False, signingPolicyChanged=False,
                            installMode=args.install_mode, automaticRelaunchClaimed=False,
                            productSourceRevision=self.target_source,
                            upgradeDriverSHA256=digest(Path(__file__)),
                            observerSourceSHA256=digest(HERE / "public-000-install-observe.swift"))
        self.controller=self.work/"native-control"
        self.updated=False
        self.baseline_profile=None
        self.save()

    def save(self):
        self.write("upgrade-smoke.json",self.receipt)

    def asset(self, release, asset_id, name, sha, byte_count=None):
        matches=[a for a in release["assets"] if a["id"]==asset_id and a["name"]==name]
        require(len(matches)==1,"Expected one exact fixed asset")
        a=matches[0]
        require(a["state"]=="uploaded" and a.get("digest")=="sha256:"+sha and
                0<a["size"]<512*1024*1024 and (byte_count is None or a["size"]==byte_count),"Fixed asset identity mismatch")
        dest=self.work/name
        with dest.open("xb") as stream:
            self.run("download_exact_asset",["gh","api","repos/"+REPO+"/releases/assets/"+str(asset_id),"-H","Accept: application/octet-stream"],
                     timeout=180,stdout=stream,log=False)
        require(dest.stat().st_size==a["size"] and digest(dest)==sha,"Downloaded asset bytes differ")
        return dest

    def verify_app(self, app, version, build, source):
        self.signature(app,install.HOST)
        self.run("staple",["xcrun","stapler","validate",app])
        self.run("Gatekeeper",["/usr/sbin/spctl","--assess","--type","execute","-vvv",app])
        info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
        require((info["CFBundleIdentifier"],info["CFBundleShortVersionString"],info["CFBundleVersion"],info["NearpaneSourceRevision"],info["NearpaneSourceState"])==
            (install.HOST,version,build,source,"clean"),"Unexpected signed App identity")
        require(info["SUFeedURL"]=="https://nearpane.com"+FEED_PATH and info["SURequireSignedFeed"] is True and
                info["SUVerifyUpdateBeforeExtraction"] is True and info["SUSignedFeedFailureExpirationInterval"]==0,
                "Unexpected signed update channel policy")
        display=self.run("app_CDHash",["/usr/bin/codesign","-dv","--verbose=4",app],log=False)
        h=re.findall(r"^CDHash=([a-f0-9]{40,64})$",(display.stdout+display.stderr).decode(),re.M)
        require(len(h)==1,"Expected one live slice signing hash")
        return {"executableSHA256":digest(app/"Contents/MacOS/NearpaneHost"),"bundleTreeSHA256":inventory(app),
                "cdHash":h[0],"publicKey":info["SUPublicEDKey"]}

    def prepare_assets(self):
        gate=self.run("Gatekeeper_status",["/usr/sbin/spctl","--status"],required=False)
        require(gate.returncode==0 and "assessments enabled" in (gate.stdout+gate.stderr).decode(errors="replace"),
                "Gatekeeper is not enabled; no setting will be changed")
        self.receipt["checks"]["GatekeeperEnabledOnRunner"]="PASS"
        require(BASE_BUILD=="149" and TARGET_BUILD=="150" and BASE_VERSION==TARGET_VERSION=="0.0.24" and
                os.environ.get("GITHUB_REF")=="refs/heads/qa/024-stage-149-1231" and self.args.release_id!=505139000,
                "Private QA handoff only; never use this verifier for a public release")
        old=self.api("/releases/505139000")
        require(old["id"]==505139000 and old["draft"] is True and old["prerelease"] is True and
                old["published_at"] is None and old["target_commitish"]==BASE_SOURCE and
                old["tag_name"]=="nearpane-engineering-0.0.24-149-8e35a53",
                "Expected the exact unpublished 149 draft")
        self.receipt.update(candidateRole="exiting", candidateSource=BASE_SOURCE, candidateExecutableSHA256=BASE_EXE,
                            scope="Private signed 149 to private 150 under isolated loopback only; never publish")
        baseline=self.asset(old,BASE_ASSET,BASE_NAME,BASE_SHA,BASE_BYTES)
        draft=self.api("/releases/"+str(self.args.release_id))
        require(draft["id"]==self.args.release_id and draft["draft"] is True and draft["prerelease"] is True and draft["published_at"] is None and
                draft["target_commitish"]==self.target_source and draft["tag_name"]==f"nearpane-engineering-{TARGET_VERSION}-{TARGET_BUILD}-{self.target_source[:7]}",
                "Target is not the exact unpublished engineering draft")
        target=self.asset(draft,self.args.zip_asset_id,TARGET_NAME,self.args.zip_sha256)
        feed=self.asset(draft,self.args.feed_asset_id,FEED_NAME,self.args.feed_sha256)
        root=ET.fromstring(feed.read_bytes())
        items=root.findall("./channel/item")
        require(len(items)==1 and items[0].findtext(NS+"version")==TARGET_BUILD and items[0].findtext(NS+"shortVersionString")==TARGET_VERSION,
                "Incorrect isolated update feed version")
        enc=items[0].findall("enclosure")
        require(len(enc)==1 and enc[0].get("url")=="https://"+HOSTNAME+target_path(self.target_source) and
                enc[0].get("length")==str(target.stat().st_size) and enc[0].get(NS+"edSignature"),
                "Unexpected signed feed enclosure")
        self.app.parent.mkdir(mode=0o700)
        self.run("extract_existing_signed_predecessor",["/usr/bin/ditto","-x","-k",baseline,self.app.parent],timeout=60)
        self.expected_app=self.work/"expected-target/Nearpane.app"
        self.expected_app.parent.mkdir(mode=0o700)
        self.run("extract_reference_target",["/usr/bin/ditto","-x","-k",target,self.expected_app.parent],timeout=60)
        a=self.verify_app(self.app,BASE_VERSION,BASE_BUILD,BASE_SOURCE)
        b=self.verify_app(self.expected_app,TARGET_VERSION,TARGET_BUILD,self.target_source)
        require(a["executableSHA256"]==BASE_EXE and a["publicKey"]==b["publicKey"],"Baseline or production key mismatch")
        self.reference=b
        self.receipt["baseline"]={**a,"source":BASE_SOURCE,"build":int(BASE_BUILD),"archiveSHA256":BASE_SHA}
        self.receipt["target"]={**b,"source":self.target_source,"build":int(TARGET_BUILD),"archiveSHA256":self.args.zip_sha256,
                                "feedSHA256":self.args.feed_sha256,"draftReleaseID":draft["id"]}
        self.cdhash=a["cdHash"]
        self.receipt["executableSHA256"]=a["executableSHA256"]
        self.catalog=json.loads((self.app/"Contents/Resources/OfficialModules.json").read_bytes())
        self.receipt["checks"]["bothExactSignedNotarizedAppIdentities"] = "PASS"
        self.save()
        return feed,target

    def control(self, operation, **kwargs):
        target=self.active_identity
        require(target is not None,"No verified active process")
        req=self.work/"native-request.json"
        req.write_text(json.dumps({"operation":operation,"pid":target["pid"],"bundlePath":target["bundlePath"],**kwargs}))
        result=self.run("native_"+operation,[self.controller,req],required=False,log=False,timeout=12)
        try: data=json.loads(result.stdout)
        except ValueError: data={}
        return result.returncode,data

    def tree(self):
        code,rows=self.control("tree",includeMenus=True)
        require(code==0 and isinstance(rows,list),"Native AX tree unavailable")
        return rows

    def node(self, ident, rows=None):
        rows = self.tree() if rows is None else rows
        nodes=[n for n in rows if n.get("id")==ident]
        labels={"np.update.primary":("下载更新","继续安装…","知道了","安装并重新打开"),"np.update.secondary":("退出时安装","取消下载")}
        if not nodes and ident in labels:
            nodes=[n for n in rows if n.get("id")=="np.update.embedded" and n.get("role")=="AXButton"
                   and self.action_title(n) in labels[ident] and "AXPress" in n.get("actions",[])]
            require(len(nodes)<=1,"Ambiguous embedded update button")
        return next((n for n in nodes if n.get("AXEnabled",True) and "frame" in n),None)

    def press(self, ident):
        button=until(lambda:self.node(ident),8,"Native control unavailable: "+ident)
        if button.get("id")=="np.update.embedded": ident=self.action_title(button)
        code,data=self.control("press",identifier=ident)
        self.receipt.setdefault("nativeActions",[]).append({"operation":"AXPress","identifier":ident,"exit":code,"receipt":data})
        self.save()
        require(code==0,"Native control rejected: "+ident)

    def notebook(self):
        if not self.node("notebook-editor-document"):
            archive = "settings-nav-memoArchive"
            legacy = int(self.build) < 141
            entry = "main-nav-library" if legacy else archive
            # 141 exposes archives directly. Only leave settings when the
            # archive itself is absent, as detail views also have a back button.
            if not self.node(entry) and (legacy or not self.node("main-go-back")):
                self.run("normal_reopen_main_window", ["/usr/bin/open", self.app])
                until(lambda: self.node("notebook-editor-document") or self.node(entry)
                      or (not legacy and self.node("main-go-back")), 8, "Main window did not reopen")
            if not self.node("notebook-editor-document"):
                if legacy:
                    self.press(entry)
                elif not self.node(archive) and self.node("main-go-back"):
                    self.press("main-go-back")
                if not self.node("notebook-editor-document"):
                    self.press(archive)
        return until(lambda:self.node("notebook-editor-document"),8,"Notebook editor did not appear")

    def write_note(self):
        node=self.notebook()
        require(not node.get("value"),"Expected empty synthetic notebook")
        code,_=self.control("click",identifier="notebook-editor-document")
        require(code==0,"Notebook editor click failed")
        code,data=self.control("type",identifier="notebook-editor-document",text=MARKER)
        require(code==0,"Actual notebook typing did not reach focused editor")
        observed=until(lambda:(lambda n:n if n and MARKER in n.get("value","") else None)(self.node("notebook-editor-document")),
                       10,"Synthetic text did not appear in the real editor")
        self.receipt["checks"]["realNotebookEditBeforeUpdate"]="PASS"
        self.receipt["syntheticMarkerSHA256"]=hashlib.sha256(MARKER.encode()).hexdigest()
        self.save()

    def settings(self):
        # Returning from notebook in 141 can reopen the previous Update page.
        # Wait for the actual view, and never press a selected/disabled row.
        def visible():
            rows=self.tree()
            return any(self.node(k,rows) for k in ("np.update.daily","np.update.status"))
        if not visible():
            if not self.node("settings-nav-app"):
                self.press("main-nav-settings")
            until(lambda:visible() or self.node("settings-nav-app"),10,"Settings did not open")
            if not visible():
                self.press("settings-nav-app")
        until(visible,10,"Update settings unavailable")

    def ready(self):
        rows=self.tree()
        # Require real rendered ready controls and target status, not merely
        # a download HTTP response. A prepared driver can require defer choice.
        status=[n for n in rows if n.get("id")=="np.update.status" or n.get("id")=="np.update.embedded"]
        text=" ".join(str(n.get(k,"")) for n in rows for k in ("AXTitle","AXDescription","value"))
        if self.node("np.update.install-now",rows) and "已准备好" in text:
            self.receipt["preparedState"]={"installNowVisible":True,"targetVersion":int(TARGET_BUILD),"statusNodes":status}
            return True
        if self.args.install_mode in ("immediate","recovery") and self.action_title(self.node("np.update.primary",rows))=="安装并重新打开":
            self.immediate_control="np.update.primary"
            self.receipt["preparedState"]={"installNowVisible":True,"targetVersion":int(TARGET_BUILD),"statusNodes":status}
            return True
        if self.args.install_mode=="on-quit" and any("已准备好，将在正常退出" in n.get("value","") for n in status if n.get("id")=="np.update.status") and self.node("np.update.check",rows):
            self.receipt["preparedState"]={"installNowVisible":False,"targetVersion":int(TARGET_BUILD),"statusNodes":status}
            return True
        secondary=self.node("np.update.secondary",rows)
        if secondary and (secondary.get("AXTitle")=="退出时安装" or secondary.get("AXDescription")=="退出时安装"):
            return "choice"
        return False

    @staticmethod
    def action_title(node):
        return (node or {}).get("AXTitle", "") or (node or {}).get("AXDescription", "")

    @staticmethod
    def visible_text(rows):
        return " ".join(str(n.get(k, "")) for n in rows for k in ("AXTitle", "AXDescription", "value"))

    def request_update_until(self, label, observed):
        """Use each currently offered native action once, then await its real result."""
        self.settings()
        checked = downloaded = False
        last_rows = []
        def advance():
            nonlocal checked, downloaded, last_rows
            last_rows = self.tree()
            if observed(last_rows):
                return last_rows
            require(not self.node("np.update.install-now", last_rows) and
                    self.action_title(self.node("np.update.primary", last_rows)) != "安装并重新打开",
                    "Faulted download unexpectedly reached installation readiness")
            primary = self.node("np.update.primary", last_rows)
            if self.action_title(primary) == "下载更新" and not downloaded:
                self.press("np.update.primary")
                downloaded = True
            elif self.node("np.update.check", last_rows) and not checked:
                self.press("np.update.check")
                checked = True
            return False
        try:
            rows = until(advance, 90, label + " did not reach the required native update state")
            self.write(label + "-native-tree.json", rows)
            return rows
        finally:
            self.write(label + "-request.json", {"checkRequested": checked,
                "downloadRequested": downloaded, "lastNativeTree": last_rows})

    def acknowledge_result_and_wait_idle(self, label):
        acknowledged = False
        def idle():
            nonlocal acknowledged
            rows = self.tree()
            require(not self.node("np.update.install-now", rows) and
                    self.action_title(self.node("np.update.primary", rows)) != "安装并重新打开",
                    "Unsuccessful transfer unexpectedly prepared an installation")
            if self.action_title(self.node("np.update.primary", rows)) == "知道了" and not acknowledged:
                self.press("np.update.primary")
                acknowledged = True
                return False
            return rows if self.node("np.update.check", rows) else False
        rows = until(idle, 20, label + " did not return to an enabled update check")
        self.write(label + "-idle-native-tree.json", rows)

    def verify_preserved_predecessor(self, label):
        old = self.active_identity
        require(old is not None, "No predecessor remains after unsuccessful update")
        observed = self.observe(label + "-processes")
        require(observed["matchingPIDs"] == [old["pid"]], "Predecessor process changed during unsuccessful update")
        identity = json.loads(self.run(label + "-identity", [self.session, "inspect", old["pid"]],
                                      required=False, log=False).stdout)
        require(identity.get("ok") is True and identity.get("target") == old,
                "Predecessor PID, process birth or live signature changed")
        package = self.verify_app(self.app, BASE_VERSION, BASE_BUILD, BASE_SOURCE)
        require(all(self.receipt["baseline"][key] == value for key, value in package.items()),
                "Unsuccessful update changed the installed predecessor")
        profile = self.profile()
        require(profile == self.baseline_profile and self.writer_held(),
                "Unsuccessful update changed the profile/modules or lost its writer")
        self.notebook()
        require(MARKER in self.node("notebook-editor-document").get("value", ""),
                "Unsuccessful update lost the actual notebook content")
        self.write(label + "-preservation.json", {"process": old, "package": package,
            "profile": profile, "notebookFiles": self.notebook_files(), "actualNotebookReadback": "PASS"})

    def verify_download_recovery(self, server):
        self.receipt["recoveryScope"] = f"private signed {BASE_BUILD} download cancellation, HTTP503 and retry toward {TARGET_BUILD}"
        self.settings()
        automatic = self.node("np.update.automatic-download")
        require(automatic is not None and automatic.get("value") in (0, 1),
                "Automatic download preference is not available for the manual recovery session")
        before = automatic["value"]
        if before == 1:
            self.press("np.update.automatic-download")
        until(lambda: (self.node("np.update.automatic-download") or {}).get("value") == 0,
              10, "Native automatic download preference did not turn off")
        self.acknowledge_result_and_wait_idle("recovery-initial-background-cycle")
        self.receipt["recoverySessionPreparation"] = {
            "automaticDownloadBefore": before, "automaticDownloadAfter": 0,
            "initialArchiveTransport": "unavailable",
            "scope": "Native preference selects a manual download with a real cancellation control; initial background failure is not an asserted recovery phase"}
        self.write("recovery-manual-session-native-tree.json", self.tree())
        self.save()
        server.set_transfer_mode("slow")
        cancellation_start = len(server.requests())
        until(lambda: self.notebook_files_if_saved(), 10, "Pre-update note was not saved")
        route = target_path(self.target_source)
        def slow_download(rows):
            return self.action_title(self.node("np.update.secondary", rows)) == "取消下载" and any(
                r["method"] == "GET" and r["path"] == route and r.get("mode") == "slow"
                for r in server.requests()[cancellation_start:])
        self.request_update_until("recovery-cancellable-download", slow_download)
        self.press("np.update.secondary")
        self.acknowledge_result_and_wait_idle("recovery-cancel")
        interrupted = until(lambda: next((r for r in server.requests()[cancellation_start:]
            if r["method"] == "GET" and r["path"] == route and r.get("mode") == "slow"
            and r.get("event") == "finished" and r.get("clientDisconnected")
            and not r["complete"] and 0 < r["byteCount"] < r["expectedBytes"]), None),
            15, "The real cancel action did not interrupt the slow transfer")
        self.receipt["cancelledTransfer"] = interrupted
        self.verify_preserved_predecessor("recovery-after-cancel")
        self.receipt["checks"]["realDownloadCancelPreservesPredecessorAndData"] = "PASS"
        self.save()

        server.set_transfer_mode("unavailable")
        request_start = len(server.requests())
        def transport_error(rows):
            return "更新未完成" in self.visible_text(rows) and any(
                r["method"] == "GET" and r["path"] == route and r.get("status") == 503
                and r.get("event") == "finished" for r in server.requests()[request_start:])
        rows = self.request_update_until("recovery-HTTP503", transport_error)
        self.receipt["downloadFailureObserved"] = {"httpStatus": 503,
            "nativeStatus": [n for n in rows if n.get("id") in ("np.update.status", "np.update.embedded")]}
        self.acknowledge_result_and_wait_idle("recovery-HTTP503")
        self.verify_preserved_predecessor("recovery-after-HTTP503")
        self.receipt["checks"]["realHTTP503PreservesPredecessorAndData"] = "PASS"
        before_restart = self.active_identity
        self.terminate("recovery-failure-normal-exit")
        self.receipt["checks"]["failedUpdateNormalExitAndWriterRelease"] = "PASS"
        require(self.launch("recovery-failure-restart", require_window=False) == self.baseline_profile,
                "Failed update restart changed the original profile")
        require(any(self.active_identity[k] != before_restart[k] for k in ("pid", "birthSeconds", "birthMicros")),
                "Failed update restart was not a new process")
        self.verify_preserved_predecessor("recovery-after-failure-restart")
        self.receipt["checks"]["failedUpdateNormalRestartAndNotebookReadback"] = "PASS"
        self.settings()
        self.acknowledge_result_and_wait_idle("recovery-restart")
        server.set_transfer_mode("normal")
        require(digest(server.work / TARGET_NAME) == self.args.zip_sha256 and
                digest(server.work / "appcast.xml") == self.args.feed_sha256,
                "Recovery must retain the original signed archive and feed bytes")
        # A fresh normal user check, followed by the unchanged successful
        # download/install path, proves recovery beyond merely dismissing errors.
        self.press("np.update.check")
        self.save()

    def stage_update(self,server):
        self.settings()
        state=False
        # Wait through a normal background session, even when a manual-check
        # button is absent during downloading. Only request manual actions
        # from real currently enabled controls and never replay a click.
        start=time.monotonic()
        deadline=start+180
        checked=primary_sent=choice_sent=False
        rows=self.tree()
        self.receipt.update(manualCheckRequested=False,manualDownloadRequested=False,installOnQuitChoiceRequested=False,
            automaticUpdateSettings=[n for n in rows if n.get("id") in ("np.update.daily","np.update.automatic-download")])
        self.save()
        while time.monotonic()<deadline:
            state=self.ready()
            if state is True:break
            if state=="choice" and not choice_sent:
                self.press("np.update.secondary");choice_sent=True
            rows=self.tree()
            primary=self.node("np.update.primary",rows)
            title=(primary or {}).get("AXTitle","") or (primary or {}).get("AXDescription","")
            if primary and title in ("下载更新","继续安装…") and not primary_sent:
                self.press("np.update.primary");primary_sent=True
            elif not state and not checked and not primary_sent and time.monotonic()-start>=30 and self.node("np.update.check",rows):
                self.press("np.update.check");checked=True
            self.receipt.update(manualCheckRequested=checked,manualDownloadRequested=primary_sent,
                installOnQuitChoiceRequested=choice_sent)
            self.save()
            time.sleep(.7)
        if state is not True:
            self.write("unprepared-update-native-tree.json",self.tree())
            self.run("unprepared-update-desktop",["/usr/sbin/screencapture","-x",self.output/"unprepared-update-desktop.png"],required=False)
            raise install.Blocked("Real Sparkle update did not become install-on-quit ready")
        actual=[r for r in server.requests() if r["method"]=="GET" and r["complete"] and
                r["path"]==target_path(self.target_source) and r["sha256"]==self.args.zip_sha256]
        require(actual,"Sparkle did not download the fixed update archive")
        self.receipt["checks"]["actualSparkleDownloadAndPreparedInstallation"]="PASS"
        self.receipt["manualDownloadRequested"]=primary_sent
        self.save()

    def notebook_files(self):
        root=Path(self.baseline_profile["root"])/"generations"/self.baseline_profile["active"]/"Nearpane"
        paths=sorted(p for p in root.glob("sidebar-notebook*") if p.is_file() and not p.is_symlink())
        require(any(MARKER.encode() in p.read_bytes() for p in paths),"Synthetic marker not preserved on disk")
        return {p.name:digest(p) for p in paths}

    def notebook_files_if_saved(self):
        try:return self.notebook_files()
        except (ValueError,OSError):return None

    def profile(self):
        if not self.updated:return super().profile()
        root=self.support/"Nearpane Alpha Profiles"
        index=self.read_json(root/"profile-index.json")
        require(index["active"]==self.baseline_profile["active"],"Active profile generation changed")
        cfg=self.read_json(root/"generations"/index["active"]/"Nearpane/host-configuration.json")
        modules=cfg["modules"]
        require(preserved_choices(self.baseline_profile["moduleChoices"], modules, BASE_BUILD, TARGET_BUILD),
                "Module choices changed across update")
        return {"root":str(root),"active":index["active"],"moduleChoices":modules}

    def install_immediately(self):
        # This is the already prepared production control, not a synthetic
        # direct call to an installation handler. Do not issue ordinary Quit
        # or open again to manufacture an automatic restart.
        self.observe_clean_exit("install-now", lambda _: self.press(getattr(self,"immediate_control","np.update.install-now")))
        self.receipt["checks"]["oldCleanExitAfterInstallNow"]="PASS"
        self.save()

    def reopen_after_replacement(self, old, immediate_started):
        self.runtime_app=None
        self.active_identity=None
        if immediate_started is None:
            self.launch("reopen-updated",require_window=False)
        else:
            self.observe_launch("automatic-relaunch-updated",require_window=False,launch_started=immediate_started)
        require(any(self.active_identity[key]!=old[key] for key in ("pid","birthSeconds","birthMicros")),
                "Updated process generation was not new")
        require(self.runtime_app==self.app,"Updated process did not run from the same installed path")
        if immediate_started is not None:
            self.receipt["checks"]["sparkleAutomaticRelaunchWithoutOpen"]="PASS"
            self.receipt["automaticRelaunchClaimed"]=True
            self.save()

    def execute(self):
        self.preflight()
        require(self.console_ready,"No usable fresh runner console")
        self.run("compile_native_control",["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","ApplicationServices","-framework","Carbon",
                  HERE/"stable-maturity/native-control.m","-o",self.controller],timeout=60)
        feed,archive=self.prepare_assets()
        with PrivateHTTPS(self,feed,archive) as server:
            # First observe an ordinary exit without a staged update. The first
            # launch may auto-download and install 150 before our second launch.
            server.set_transfer_mode("unavailable")
            self.baseline_profile=self.launch("first-launch",require_window=True)
            require(self.runtime_app==self.app,"Predecessor is translocated, cannot qualify in-place update")
            old=self.active_identity
            self.write_note()
            if self.args.install_mode == "recovery":
                self.verify_download_recovery(server)
                old = self.active_identity
            witness=Path("build/p0-stage")
            def observe_peer(phase):
                if not witness.is_dir():return
                obs=json.loads((witness/"peer.json").read_bytes())
                require(time.time()-obs["time"]<3,"Stale pre-exit observation")
                result=subprocess.check_output(["./Read149",str(obs["pid"]),"windows"],text=True)
                obs.update(ax=result,confirmed=obs["mini"] and not obs["controlMini"] and "149 Document minimized=1" in result and "149 Control minimized=0" in result)
                (witness/(phase+".json")).write_text(json.dumps(obs))
                print(phase,obs,flush=True)
            require(BASE_BUILD=="149" and self.args.install_mode=="on-quit" and witness.is_dir(),"Missing Stage 149 runner")
            until(lambda:self.notebook_files_if_saved(),12,"Note missing")
            observe_peer("ordinary-before")
            self.terminate("ordinary-exit")
            observe_peer("ordinary-stopped")
            require(not any(r.get("complete") and r.get("sha256")==self.args.zip_sha256 for r in server.requests()), "Unexpected update before ordinary exit")
            server.set_transfer_mode("normal")
            require(self.launch("ordinary-restore",require_window=False)==self.baseline_profile,"Profile mismatch")
            old=self.active_identity
            require(MARKER in self.notebook().get("value",""),"Ordinary exit lost note")
            observe_peer("ordinary-reopened")
            self.receipt["checks"]["ordinaryExitReadbackBeforeUpgrade"]="PASS"
            self.stage_update(server)
            self.receipt["notebookFilesBeforeQuit"]=until(lambda:self.notebook_files_if_saved(),10,
                "Accepted edit did not reach persistent notebook data before quit")
            self.save()
            observe_peer("exit-before")
            # No manual replacement, force quit or relaunch while waiting for
            # Sparkle to perform the real in-place replacement.
            immediate_started=None
            before=None
            if self.args.install_mode in ("immediate", "recovery"):
                immediate_started=time.time()
                self.install_immediately()
            else:
                self.terminate("install-on-normal-exit")
                self.receipt["checks"]["oldNormalExitAndWriterRelease"]="PASS"
                before=self.notebook_files()
            def replaced():
                try:
                    info=plistlib.loads((self.app/"Contents/Info.plist").read_bytes())
                    return info.get("CFBundleVersion")==TARGET_BUILD
                except (OSError,ValueError):return False
            until(replaced,75,"Sparkle did not replace the same installed application")
            installed=self.verify_app(self.app,TARGET_VERSION,TARGET_BUILD,self.target_source)
            require(installed==self.reference,"Installed bundle differs from the frozen target ZIP")
            if immediate_started is None:
                require(self.notebook_files()==before,"Notebook files changed during actual replacement")
                self.receipt["checks"][f"samePathExactNotarized{TARGET_BUILD}ReplacementAndDataPreserved"]="PASS"
                self.receipt["notebookFilesAfterQuitAndReplacement"]=before
                self.receipt["notebookFileObservationBoundary"]="Accepted text was present before quit; file hashes observed after old normal exit and again at verified replacement before new launch. The replacement may already have completed at the first post-quit read."
            else:
                self.receipt["checks"][f"samePathExactNotarized{TARGET_BUILD}Replacement"]="PASS"
                self.receipt["notebookFilesAfterReplacementOrRelaunch"]=self.notebook_files()
                self.receipt["notebookFileObservationBoundary"]="The automatic relaunch may already be running during the post-replacement read. Verify accepted text and profile readback; do not claim an unobserved writer-free interval or byte invariance across the new launch."
            observe_peer("after-replacement")
            self.updated=True
            install.VERSION,install.BUILD=TARGET_VERSION,TARGET_BUILD
            self.args.expected_source=self.target_source
            self.version,self.build=TARGET_VERSION,TARGET_BUILD
            self.cdhash=installed["cdHash"]
            self.receipt["executableSHA256"]=installed["executableSHA256"]
            self.reopen_after_replacement(old, immediate_started)
            # Only after verifying the live new process can we reveal its
            # existing main window for the notebook readback.
            self.notebook()
            require(MARKER in self.node("notebook-editor-document").get("value",""),"Updated app did not reopen the existing synthetic note")
            self.receipt["checks"]["updatedNormalOpenProfileAndNotebookReadback"]="PASS"
            observe_peer("updated-active")
            self.terminate("updated-normal-exit")
            self.receipt["checks"]["updatedNormalExitAndWriterRelease"]="PASS"
            self.receipt["status"]=f"PASS_REAL_SPARKLE_PRIVATE_{BASE_BUILD}_TO_{TARGET_BUILD}" + ("_IMMEDIATE" if immediate_started is not None else "")
            if self.args.install_mode == "recovery":
                self.receipt["checks"]["realRetryAfterCancelAndHTTP503CompletesUpgrade"] = "PASS"
                self.receipt["status"] += "_AFTER_CANCEL_AND_HTTP503"
            self.receipt["productOutcome"]="PASS"
            self.save()


def main():
    if len(sys.argv)==4 and sys.argv[1]=="--serve":
        serve(Path(sys.argv[2]), sys.argv[3]);return
    hosted()
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release-id",type=int,required=True)
    parser.add_argument("--zip-asset-id",type=int,required=True)
    parser.add_argument("--zip-sha256",required=True)
    parser.add_argument("--feed-asset-id",type=int,required=True)
    parser.add_argument("--feed-sha256",required=True)
    parser.add_argument("--expected-source",required=True)
    parser.add_argument("--install-mode", choices=("on-quit", "immediate", "recovery"), default="on-quit",
                        help="recovery: actual download cancellation and HTTP503, normal restart, then successful immediate upgrade")
    parser.add_argument("--output",type=Path,required=True)
    parser.add_argument("--baseline-build", choices=tuple(BASELINES), default=BASE_BUILD)
    args=parser.parse_args()
    select_baseline(args.baseline_build)
    validate_target(args, os.environ.get("GITHUB_SHA"))
    smoke=Upgrade(args)
    exitcode=1
    try:
        smoke.execute();exitcode=0
    except install.Blocked as error:
        smoke.receipt.update(status="BLOCKED",reason=str(error));exitcode=2
    except Exception as error:
        smoke.receipt.update(status="FAIL",reason=str(error))
    finally:
        smoke.receipt["finishedAt"]=install.now()
        smoke.receipt["activeOwnedProcessAtFinish"]=smoke.active_identity
        smoke.receipt["forceTerminationUsed"]=False
        smoke.receipt["decision"]="HOLD"
        smoke.save()
        print(json.dumps({"status":smoke.receipt["status"],"reason":smoke.receipt.get("reason"),"checks":smoke.receipt["checks"]},ensure_ascii=False))
    raise SystemExit(exitcode)


if __name__=="__main__":
    main()
