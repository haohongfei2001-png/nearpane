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
BASE_SOURCE = "ef3ba8739587fe2cc17217132878a9bd9b20d6f9"
BASE_BUILD, BASE_VERSION = "129", "0.0.9"
BASE_SHA = "945537c23b0e36e7bace7389e917e7994d7402fb38b953d4b497e2c3942a55d2"
BASE_BYTES = 25131053
BASE_EXE = "936d65b37c7966d72c776308822a8351d2de3cbe1ac0ea28a30251bbea0090f6"
BASE_ASSET = 855009971
TARGET_SOURCE = "10881c657995782997c350181551a5cf0bfa1a27"
TARGET_VERSION, TARGET_BUILD = "0.0.11", "131"
TARGET_NAME = "Nearpane-0.0.11-131-arm64.zip"
TARGET_PATH = "/updates/nearpane/qualification-10881c6/" + TARGET_NAME
FEED_NAME = "private-upgrade-129-to-131-appcast.xml"
MARKER = "NP_PRIVATE_SIGNED_UPGRADE_129_TO_131"
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
HOSTS = Path("/etc/hosts")
SYSTEM_KEYCHAIN = "/Library/Keychains/System.keychain"


def hosted():
    require(sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("RUNNER_OS") == "macOS"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and os.environ.get("GITHUB_REPOSITORY") == REPO
            and os.environ.get("RUNNER_TEMP"), "Restricted to an ephemeral repository-owned GitHub-hosted macOS runner")
    require(not os.environ.get("CFFIXED_USER_HOME") and not any(k.startswith("NEARPANE_") for k in os.environ),
            "Refusing a fixture/home override")


def serve(work):
    # Root is used only to bind loopback port 443. Drop it before handling
    # requests. This path never serves arbitrary files, redirects, or queries.
    require(os.geteuid() == 0 and os.environ.get("SUDO_UID") and os.environ.get("SUDO_GID"),
            "HTTPS listener must be started by the disposable runner")
    uid, gid = int(os.environ["SUDO_UID"]), int(os.environ["SUDO_GID"])
    require(work.resolve() == work and work.stat().st_uid == uid and
            work.name == "private-https" and work.parent.name.startswith("nearpane-install-"),
            "Unexpected fixture directory")
    routes = {FEED_PATH: work / "appcast.xml", TARGET_PATH: work / TARGET_NAME}

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_HEAD(self): self.respond(False)
        def do_GET(self): self.respond(True)
        def respond(self, body):
            path = urllib.parse.urlsplit(self.path).path
            item = routes.get(path)
            if self.headers.get("Host", "").split(":")[0] != HOSTNAME or item is None:
                self.send_error(404)
                return
            raw = item.read_bytes()
            self.send_response(200)
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Content-Type", "application/xml" if path == FEED_PATH else "application/octet-stream")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            complete = False
            try:
                if body: self.wfile.write(raw)
                complete = True
            finally:
                with (work / "requests.jsonl").open("a") as f:
                    f.write(json.dumps({"path": path, "method": self.command, "byteCount": len(raw) if body and complete else 0,
                        "sha256": hashlib.sha256(raw).hexdigest(), "complete": complete,
                        "at": install.now()}) + "\n")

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


class PrivateHTTPS:
    def __init__(self, smoke, feed, archive):
        self.smoke = smoke
        self.work = smoke.work / "private-https"
        self.work.mkdir(mode=0o700)
        shutil.copyfile(feed, self.work / "appcast.xml")
        shutil.copyfile(archive, self.work / TARGET_NAME)
        self.original = HOSTS.read_bytes()
        require(not re.search(rb"(?m)^[^#\n]*\bnearpane\.com\b", self.original),
                "Runner already overrides the production hostname")
        self.replacement = self.original.rstrip(b"\n") + b"\n127.0.0.1 nearpane.com # nearpane-isolated-qualification\n::1 nearpane.com # nearpane-isolated-qualification\n"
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
                self.proc = subprocess.Popen(["sudo", "-n", sys.executable, str(Path(__file__).resolve()), "--serve", str(w)],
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
        self.receipt.update(sourceRevision=self.target_source, scope="unmodified signed public 129 to exact notarized draft 131 using real Sparkle; isolated runner-only HTTPS endpoint", status="RUNNING",
                            sourceBuild=129,targetBuild=131,productionFeedChanged=False, signingPolicyChanged=False)
        self.controller=self.work/"native-control"
        self.updated=False
        self.baseline_profile=None
        self.retained_screenshot=None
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
        old=self.api("/releases/tags/nearpane-v0.0.9")
        require(old["draft"] is False and old["prerelease"] is False and old["published_at"] and old["target_commitish"]==BASE_SOURCE,
                "Published predecessor changed")
        baseline=self.asset(old,BASE_ASSET,"Nearpane-0.0.9-129-arm64.zip",BASE_SHA,BASE_BYTES)
        draft=self.api("/releases/"+str(self.args.release_id))
        require(draft["draft"] is True and draft["prerelease"] is True and draft["published_at"] is None and
                draft["target_commitish"]==self.target_source and draft["tag_name"]=="nearpane-engineering-0.0.11-131-10881c6",
                "Target is not the exact unpublished engineering draft")
        target=self.asset(draft,self.args.zip_asset_id,TARGET_NAME,self.args.zip_sha256)
        feed=self.asset(draft,self.args.feed_asset_id,FEED_NAME,self.args.feed_sha256)
        root=ET.fromstring(feed.read_bytes())
        items=root.findall("./channel/item")
        require(len(items)==1 and items[0].findtext(NS+"version")=="131" and items[0].findtext(NS+"shortVersionString")=="0.0.11",
                "Incorrect isolated update feed version")
        enc=items[0].findall("enclosure")
        require(len(enc)==1 and enc[0].get("url")=="https://"+HOSTNAME+TARGET_PATH and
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
        self.receipt["baseline"]={**a,"source":BASE_SOURCE,"build":129,"archiveSHA256":BASE_SHA}
        self.receipt["target"]={**b,"source":self.target_source,"build":131,"archiveSHA256":self.args.zip_sha256,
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
        nodes=[n for n in (self.tree() if rows is None else rows) if n.get("id")==ident]
        return next((n for n in nodes if n.get("AXEnabled",True) and "frame" in n),None)

    def press(self, ident):
        until(lambda:self.node(ident),8,"Native control unavailable: "+ident)
        code,data=self.control("press",identifier=ident)
        self.receipt.setdefault("nativeActions",[]).append({"operation":"AXPress","identifier":ident,"exit":code,"receipt":data})
        self.save()
        require(code==0,"Native control rejected: "+ident)

    def notebook(self):
        if not self.node("notebook-editor-document"):
            if not self.node("main-nav-library"):
                # A normal reopen can reveal a menu-bar-only existing app, and
                # does not replace it or alter its profile.
                self.run("normal_reopen_main_window",["/usr/bin/open",self.app])
            self.press("main-nav-library")
            if not self.node("notebook-editor-document"):self.press("settings-nav-memoArchive")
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
        if not self.node("np.update.check") and not self.node("np.update.install-now") and not self.node("np.update.embedded"):
            self.press("main-nav-settings")
            self.press("settings-nav-app")
        until(lambda:self.node("np.update.daily") or self.node("np.update.status"),10,"Update settings unavailable")

    def ready(self):
        rows=self.tree()
        # Require real rendered ready controls and target status, not merely
        # a download HTTP response. A prepared driver can require defer choice.
        status=[n for n in rows if n.get("id")=="np.update.status" or n.get("id")=="np.update.embedded"]
        text=" ".join(str(n.get(k,"")) for n in rows for k in ("AXTitle","AXDescription","value"))
        if self.node("np.update.install-now",rows) and "已准备好" in text:
            self.receipt["preparedState"]={"installNowVisible":True,"targetVersion":131,"statusNodes":status}
            return True
        secondary=self.node("np.update.secondary",rows)
        if secondary and (secondary.get("AXTitle")=="退出时安装" or secondary.get("AXDescription")=="退出时安装"):
            return "choice"
        return False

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
                r["path"]==TARGET_PATH and r["sha256"]==self.args.zip_sha256]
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
        modules=sorted(cfg["modules"],key=lambda x:x["id"])
        require(modules==self.baseline_profile["moduleChoices"],"Module choices changed across update")
        return {"root":str(root),"active":index["active"],"moduleChoices":modules}

    def screenshot_installation(self):
        return (Path(self.baseline_profile["root"])/"generations"/self.baseline_profile["active"]/
                "Nearpane/Modules/Installed"/install.RIFTLET)

    def current_module_choices(self):
        cfg=Path(self.baseline_profile["root"])/"generations"/self.baseline_profile["active"]/"Nearpane/host-configuration.json"
        return sorted(self.read_json(cfg)["modules"],key=lambda x:x["id"])

    def screenshot_enabled(self):
        return (self.node("module-enabled-"+install.RIFTLET) or {}).get("value") in (1,"1",True)

    def observe_screenshot_module(self):
        path=self.screenshot_installation()
        item=next(x for x in self.catalog["modules"] if x["id"]==install.RIFTLET)
        receipt=self.read_json(path/"install-receipt.json")
        require(receipt["id"]==item["id"] and receipt["archiveSHA256"]==item["sha256"]
                and receipt["version"]==item["version"],"Retained screenshot receipt differs from original signed catalog")
        bundle=path/item["bundleName"]
        self.signature(bundle,item["bundleIdentifier"])
        return {"receiptSHA256":digest(path/"install-receipt.json"),"bundleTreeSHA256":inventory(bundle),
                "archiveSHA256":receipt["archiveSHA256"],"version":receipt["version"]}

    def prepare_screenshot_state(self):
        mode=self.args.module_state
        if mode=="absent":return
        ident=install.RIFTLET
        self.press("main-nav-modules")
        path=self.screenshot_installation()
        require(not path.exists(),"Unexpected initial screenshot installation")
        self.press("module-download-"+ident)
        until(lambda:self.node("module-enabled-"+ident) and (path/"install-receipt.json").is_file(),
              60,"Public 129 screenshot module did not install")
        original=self.observe_screenshot_module()
        if not self.screenshot_enabled():
            self.press("module-enabled-"+ident)
        until(self.screenshot_enabled,12,"Public 129 screenshot module did not enable")
        if mode in ("disabled","removed"):
            self.press("module-enabled-"+ident)
            until(lambda:not self.screenshot_enabled(),12,"Screenshot module did not disable")
        if mode=="removed":
            anchor=until(lambda:self.node("module-actions-"+ident),8,"Module menu unavailable")
            code,data=self.control("click",identifier="module-actions-"+ident)
            require(code==0,"Physical module menu click failed")
            time.sleep(.4)
            code,data=self.control("ownedMenuChoice",anchor=anchor["frame"],title="卸载模块")
            require(code==0,"Actual uninstall menu item unavailable")
            def confirmation():
                rows=self.tree()
                matches=[n for n in rows if n.get("role")=="AXButton" and "frame" in n and
                         n.get("AXEnabled",True) and (n.get("AXTitle")=="卸载模块" or n.get("AXDescription")=="卸载模块")]
                return matches[0] if len(matches)==1 else None
            until(confirmation,12,"Actual uninstall confirmation unavailable")
            code,data=self.control("click",identifier="卸载模块")
            require(code==0,"Uninstall confirmation click failed")
            until(lambda:not path.exists() and self.node("module-download-"+ident),25,"Old module not uninstalled")
        self.baseline_profile["moduleChoices"]=until(
            lambda:(lambda rows:rows if next(x["enabled"] for x in rows if x["id"]==ident)==(mode=="enabled") else None)(
                self.current_module_choices()),12,"Module preference did not persist")
        self.retained_screenshot=original if mode!="removed" else None
        self.receipt["screenshotBeforeUpgrade"]={"state":mode,"original":original,"current":self.retained_screenshot}
        self.receipt["checks"]["oldPublicModuleStatePrepared"]="PASS"
        self.save()

    def verify_screenshot_state(self):
        mode=self.args.module_state
        if mode=="absent":return
        ident=install.RIFTLET
        path=self.screenshot_installation()
        self.press("main-nav-modules")
        if mode=="removed":
            until(lambda:self.node("module-download-"+ident),12,"Explicitly removed module did not remain downloadable")
            require(not path.exists() and not self.node("module-enabled-"+ident),"Removed module resurrected across upgrade")
        else:
            until(lambda:self.node("module-enabled-"+ident),12,"Verified old module no longer appears installed")
            require(self.screenshot_enabled()==(mode=="enabled"),"Screenshot enabled choice changed across upgrade")
            require(self.observe_screenshot_module()==self.retained_screenshot,"Old signed screenshot module or receipt changed")
        self.press("main-nav-library")
        if mode=="enabled":
            until(lambda:self.node("settings-nav-screenshotArchive"),12,"Enabled retained screenshot archive is unavailable")
            self.press("settings-nav-screenshotArchive")
        else:
            require(not self.node("settings-nav-screenshotArchive"),"Inactive screenshot module occupies the normal library")
        self.receipt["checks"]["signedUpgradeRetainedScreenshotState"]="PASS"
        self.receipt["screenshotAfterUpgrade"]={"state":mode,"current":self.retained_screenshot,
            "newModuleDownloaded":False,"scope":"Old verified bytes and actual module UI; no new module tag published at test start"}
        self.save()

    def execute(self):
        self.preflight()
        require(self.console_ready,"No usable fresh runner console")
        self.run("compile_native_control",["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","ApplicationServices","-framework","Carbon",
                  HERE/"stable-maturity/native-control.m","-o",self.controller],timeout=60)
        feed,archive=self.prepare_assets()
        with PrivateHTTPS(self,feed,archive) as server:
            self.baseline_profile=self.launch("first-launch",require_window=True)
            require(self.runtime_app==self.app,"Predecessor is translocated, cannot qualify in-place update")
            old=self.active_identity
            self.prepare_screenshot_state()
            self.write_note()
            self.stage_update(server)
            self.receipt["notebookFilesBeforeQuit"]=until(lambda:self.notebook_files_if_saved(),10,
                "Accepted edit did not reach persistent notebook data before quit")
            self.save()
            # No manual replacement, force quit or relaunch while waiting for
            # Sparkle to perform the real in-place replacement.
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
            require(self.notebook_files()==before,"Notebook files changed during actual replacement")
            self.receipt["checks"]["samePathExactNotarized131ReplacementAndDataPreserved"]="PASS"
            self.receipt["notebookFilesAfterQuitAndReplacement"]=before
            self.receipt["notebookFileObservationBoundary"]="Accepted text was present before quit; file hashes observed after old normal exit and again at verified replacement before new launch. The replacement may already have completed at the first post-quit read."
            self.updated=True
            install.VERSION,install.BUILD=TARGET_VERSION,TARGET_BUILD
            self.args.expected_source=self.target_source
            self.version,self.build=TARGET_VERSION,TARGET_BUILD
            self.cdhash=installed["cdHash"]
            self.receipt["executableSHA256"]=installed["executableSHA256"]
            self.runtime_app=None
            self.active_identity=None
            new=self.launch("reopen-updated",require_window=False)
            require(self.active_identity["pid"]!=old["pid"] or
                    self.active_identity["birthSeconds"]!=old["birthSeconds"],"Updated process generation was not new")
            self.notebook()
            require(MARKER in self.node("notebook-editor-document").get("value",""),"Updated app did not reopen the existing synthetic note")
            self.receipt["checks"]["updatedNormalOpenProfileAndNotebookReadback"]="PASS"
            self.verify_screenshot_state()
            self.terminate("updated-normal-exit")
            self.receipt["checks"]["updatedNormalExitAndWriterRelease"]="PASS"
            self.receipt["status"]="PASS_REAL_SPARKLE_PRIVATE_129_TO_131"
            self.receipt["productOutcome"]="PASS"
            self.receipt["automaticRelaunchClaimed"]=False
            self.save()


def main():
    if len(sys.argv)==3 and sys.argv[1]=="--serve":
        serve(Path(sys.argv[2]));return
    hosted()
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release-id",type=int,required=True)
    parser.add_argument("--zip-asset-id",type=int,required=True)
    parser.add_argument("--zip-sha256",required=True)
    parser.add_argument("--feed-asset-id",type=int,required=True)
    parser.add_argument("--feed-sha256",required=True)
    parser.add_argument("--expected-source",required=True)
    parser.add_argument("--output",type=Path,required=True)
    parser.add_argument("--module-state",choices=("absent","enabled","disabled","removed"),default="absent")
    args=parser.parse_args()
    require(args.expected_source==TARGET_SOURCE and args.release_id==477553242 and
            args.zip_asset_id==863198557 and args.feed_asset_id==863198701 and
            args.zip_sha256=="63483e378f48d68f44ce7416a5f3cfdc5bdb8fc4a9eab69c3330bfd8e3ba3080" and
            args.feed_sha256=="46775f2e6cad732a06bb7a91657d19350c34464b261e0e040ca6a5423c86c796",
            "Only the explicitly frozen private 129-to-131 qualification is admitted")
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
