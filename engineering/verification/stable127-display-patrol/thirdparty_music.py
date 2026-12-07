"""Bounded offline document playback on a fresh GitHub-hosted macOS desktop."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import subprocess
import sys
import time
import wave

src = Path(__file__).resolve().parent
tmp = Path(os.environ["RUNNER_TEMP"])
out = tmp / "nearpane-display-receipts"
work = tmp / "signed-offline-player"
app = Path("/Applications/Nearpane.app")
bundle = "com.netease.163music"
host_id = "com.holdsnow.nearpane.alpha"
titles = ["NP127Amber", "NP127Indigo"]
vendor_url = "https://d1.music.126.net/dmusic/NeteaseCloudMusic_Music_official_3.1.9.3364.dmg"
vendor_sha = "6e117a5db6957650fff187cd6c8a3970d8784685ee72ec1cb97f957b46d4d5f7"


def record(event, **data):
    with (out / "netease-music.jsonl").open("a") as f:
        print(json.dumps(dict(event=event, utc=datetime.datetime.now(datetime.timezone.utc).isoformat(), **data)), file=f, flush=True)


def run(*args, wait=12):
    return subprocess.run(list(map(str, args)), capture_output=True, timeout=wait)


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def info(identifier, inspect=False):
    args = [work / "probe", identifier]
    if inspect:
        args.append("inspect")
    r = run(*args, wait=12)
    return json.loads(r.stdout) if r.returncode == 0 else []


def read_media(adapter):
    p = run("perl", adapter, adapter.parent / "MediaRemoteAdapter.framework", "get",
            "--micros", "--allow-missing-title", "--no-artwork", wait=7)
    if p.returncode:
        return []
    state = json.loads(p.stdout) if p.stdout.strip() else []
    return state if isinstance(state, list) else [state]


def marks(adapter, pid):
    return [dict(title=next((s for s in titles if s in str(r.get("title", ""))), None),
                 playing=bool(r.get("playing")), pidOK=r.get("processIdentifier")==pid)
            for r in read_media(adapter) if bundle in (r.get("bundleIdentifier"),r.get("parentApplicationBundleIdentifier"))]


def signed_read(adapter, pid, host_pid, ax):
    sources = marks(adapter, pid)
    arr = run(ax, "tree", wait=7)
    rows = json.loads(arr.stdout) if arr.returncode==0 else []
    text = json.dumps(rows, ensure_ascii=False)
    product = info(host_id, True)
    require(len(product)==1 and product[0]["pid"]==host_pid, "signed process changed")
    ocr = product[0]
    matched = next((r["title"] for r in sources if r["pidOK"] and r["playing"] and r["title"] and
                    (r["title"] in text or ocr["amber" if r["title"]==titles[0] else "indigo"])), None)
    record("paired-readback", actualSystemSource=sources, formalReadAX=bool(rows), formalWindowCount=ocr["windows"],
           formalOCRLines=ocr["ocrRead"], formalRecognizedTitles=[s for s in titles if s in text],
           formalOCRKnown=[ocr["amber"],ocr["indigo"]], sameTrack=matched)
    return matched, rows


def main():
    require(os.geteuid()!=0 and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and
            os.environ.get("USER")=="runner" and platform.machine()=="arm64" and
            int(platform.mac_ver()[0].split(".")[0])>=26,"requires compatible disposable Apple Silicon desktop")
    work.mkdir();out.mkdir(exist_ok=True)
    binary=app/"Contents/MacOS/NearpaneHost"
    require(hashlib.sha256(binary.read_bytes()).hexdigest()=="319f25ad2c0fa3e2e8d2fd441a3d385eb80d7d83e883e4ec85cd49998ff4b993","release mismatch")
    require(run("swiftc",src/"VendorProbe.swift","-o",work/"probe",wait=70).returncode==0,"native observation helper did not compile")
    hosts=info(host_id)
    if not hosts:
        run("open","-gj","-a",app);time.sleep(3);hosts=info(host_id)
    require(len(hosts)==1 and hosts[0]["path"]==str(app),"signed desktop application not registered")
    host_pid=hosts[0]["pid"]
    require(not any(info(b) for b in [bundle,"com.spotify.client","com.tencent.QQMusicMac","com.apple.Music"]),"existing music process")
    zipfile=app/"Contents/Resources/BundledModules/Nearpane-0.0.7-127-lyrics.zip"
    require(run("ditto","-x","-k",zipfile,work/"bundled",wait=25).returncode==0,"bundled media adapter unavailable")
    adapter=next((work/"bundled").rglob("mediaremote-adapter.pl"))
    require(not any(r.get("playing") for r in read_media(adapter)),"another media stream active")
    files=[]
    for name,duration in zip(titles,[95,117]):
        filename=work/(name+".wav")
        with wave.open(str(filename),"wb") as output:
            output.setparams((1,2,8000,0,"NONE","not compressed"));output.writeframes(bytes(16000*duration))
        files.append(filename)
    dmg=work/"source.dmg"; mount=work/"volume";mount.mkdir()
    require(run("curl","--fail","--location","--silent","--show-error","--max-time","85","-o",dmg,vendor_url,wait=90).returncode==0,"vendor download unavailable")
    with dmg.open("rb") as f:
        digest=hashlib.file_digest(f,"sha256").hexdigest() if hasattr(hashlib,"file_digest") else hashlib.sha256(f.read()).hexdigest()
    require(digest==vendor_sha,"vendor image digest mismatch")
    require(run("xattr","-w","com.apple.quarantine",f"0083;{int(time.time()):x};NearpaneQA;",dmg).returncode==0,"unable to mark downloaded image")
    require(run("spctl","--assess","--type","open","--context","context:primary-signature",dmg,wait=30).returncode==0,"image assessment failed")
    owned=None; mounted=False; before=[]; commands=0
    try:
        require(run("diskutil","image","attach","--nobrowse","--readOnly","--mountOptions","nosuid,nodev,nobrowse","--mountPoint",mount,"--plist",dmg,wait=30).returncode==0,"cannot attach read-only vendor image")
        mounted=True
        vendor=mount/"NeteaseMusic.app"
        identity=plistlib.loads((vendor/"Contents/Info.plist").read_bytes())
        authority=run("codesign","-dv","--verbose=4",vendor).stderr
        require(identity["CFBundleIdentifier"]==bundle and identity["CFBundleVersion"]=="3364" and b"TeamIdentifier=43B53CMF9D" in authority and run("codesign","--verify","--deep","--strict",vendor,wait=30).returncode==0 and run("spctl","--assess","--type","execute",vendor,wait=30).returncode==0,"vendor signing qualification failed")
        record("qualification",system=platform.mac_ver()[0],arch=platform.machine(),signedHostSHA=hashlib.sha256(binary.read_bytes()).hexdigest(),vendorSHA=digest,version=identity.get("CFBundleShortVersionString"),outboundNetworkDenied=True,existingPlayers=0,hostPID=host_pid)
        owned=subprocess.Popen(["/usr/bin/sandbox-exec","-p","(version 1)(allow default)(deny network-outbound)",vendor/"Contents/MacOS"/identity["CFBundleExecutable"]],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        for _ in range(13):
            before=info(bundle)
            if owned.poll() is not None or (len(before)==1 and before[0]["windows"]):break
            time.sleep(.6)
        require(owned.poll() is None and len(before)==1 and before[0]["pid"]==owned.pid and before[0]["path"]==str(vendor),"owned signed vendor not registered at mounted path")
        intro=info(bundle,True)[0]
        record("vendor-window",windows=intro["windows"],screen=intro["screen"],recognizedTextLines=intro["ocrRead"],requiresConsent=intro["consentText"])
        require(not intro["consentText"],"first-use consent or account gate")
        require(intro["windows"]>0,"vendor did not present a window")
        opened=run("open","-g","-a",vendor,*files,wait=7)
        record("native-open-documents",status=opened.returncode,ownedFiles=2)
        require(opened.returncode==0,"document entry failed")
        ax=tmp/"np-ax"
        for _ in range(7):
            require(owned.poll() is None,"external player quit")
            current=info(bundle,True)
            require(len(current)==1 and current[0]["pid"]==owned.pid and not current[0]["consentText"],"vendor changed or requires user consent")
            matched,rows=signed_read(adapter,owned.pid,host_pid,ax)
            if matched:break
            time.sleep(.9)
        else:raise RuntimeError("could not pair actual playing source with signed music board")
        for label in ["Next track","Previous track"]*5:
            desired={"Next track":["Next track","Next","下一首"],"Previous track":["Previous track","Previous","上一首"]}[label]
            button=next((v for row in rows if row.get("role")=="AXButton" for v in (row.get("desc"),row.get("title")) if v in desired),None)
            require(button and matched,"targeted signed board control or owned track unavailable")
            state=marks(adapter,owned.pid)
            require(any(r["pidOK"] and r["title"]==matched and r["playing"] for r in state),"playback no longer owned")
            require(run(ax,"press",button,wait=5).returncode==0,"signed board action unavailable")
            previous=matched;matched=None
            for _ in range(4):
                current,rows=signed_read(adapter,owned.pid,host_pid,ax)
                if current and current!=previous:matched=current;break
                time.sleep(.4)
            record("signed-change",control=label,before=previous,after=matched)
            require(matched,"distinct next source and signed board could not both be observed");commands+=1
        record("verified",pairedCommands=commands)
    finally:
        if owned and owned.poll() is None:
            owned.terminate()
            try:owned.wait(5)
            except subprocess.TimeoutExpired:record("vendor-exit-timeout")
        detached=run("hdiutil","detach",mount,wait=15).returncode==0 if mounted else None
        record("cleanup",ownedExternalStopped=not owned or owned.poll() is not None,detached=detached,pairedCommands=commands)


if __name__=="__main__":
    try:main()
    except Exception as exc:
        record("blocked",reason=str(exc)[:200]);sys.exit(0)
