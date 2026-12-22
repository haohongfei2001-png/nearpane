"""Read the ordinary signed Host's public module management page without dispatching a window."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
from uuid import UUID, uuid4

from r4_sidebar_controls_evidence import CANON, HOST, IDS, indexed, require
from r4_sidebar_evidence import rect

HERE = Path(__file__).resolve().parent
FAMILY = "ordinaryManagement.v1"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def inventory_hash(items):
    return digest(json.dumps(items,sort_keys=True,separators=(",",":")).encode())


def verify_control_visibility(row, control):
    if control["topWindow"] == row["window"]:
        require("composite" not in control, "Unexpected composite for a directly exposed original control")
        return
    proof = control.get("composite", {})
    candidates = [c for c in row.get("visibleCandidates", []) if c["identifier"] == control["identifier"]]
    require(len(candidates) == 1, "Missing the unique control below the enrolled Dock surface")
    candidate = candidates[0]
    require(row["frontPID"] == row["hostPID"] and candidate["composite"] == proof and
            candidate["topBundle"] == "com.apple.dock" and candidate["topLayer"] == proof["dockLayer"] == 20 and
            candidate["topNumber"] == control["topWindow"] == proof["dockWindow"] > 0 and
            candidate["topPID"] == proof["dockPID"] > 1 and proof["dockBirth"] > 0 and
            candidate["hitPID"] == row["hostPID"] and candidate["hitError"] == 0 and candidate["originalTopWindow"] is False and
            candidate["originalControlHit"] is True and candidate["frame"] == control["frame"] and
            proof["filter"] in ("exactDockWindow","soleDockSurfaceInCrop") and proof["visible"] is True,
            "Different Dock cover or original AX receiver")
    x,y,w,h = rect(control["frame"])
    crop = [math.floor(x),math.floor(y),math.ceil(x+w)-math.floor(x),math.ceil(y+h)-math.floor(y)]
    require(proof["crop"] == crop and proof["totalPixels"] == crop[2]*crop[3] and
            4 <= crop[2] <= 240 and 4 <= crop[3] <= 120 and
            all(re.fullmatch("[0-9a-f]{64}",proof[key]) for key in ("original","excludingDock","excludingHost","repeated")) and
            proof["original"] == proof["excludingDock"] == proof["repeated"] != proof["excludingHost"] and
            type(proof["changedWithoutHost"]) is int and 0 < proof["changedWithoutHost"] <= proof["totalPixels"] and
            proof["changedWithoutHost"]*25 >= proof["totalPixels"] and 8 <= proof["centerDeltaWithoutHost"] <= 255,
            "The original pixels must be visible on the composed display and disappear without their Host")


def verify_reads(rows, nonce, code):
    require(isinstance(rows,list) and 3 <= len(rows) <= 270, "two original reads and an ordinary completion required")
    original = rows[0]
    executable = original["hostExecutable"]
    path = Path(executable)
    require(path.is_absolute() and str(path) == executable and ".." not in path.parts and len(path.parts) >= 5
            and path.parts[-3:] == ("Contents","MacOS","NearpaneHost") and path.parents[2].suffix.lower() == ".app",
            "ordinary Host path is not an app executable")
    expected = {"hostExecutable":executable,"hostCDHash":code}
    for key in ("hostPID","hostBirth","window"):
        value = original[key]
        require(type(value) is int and value > (1 if key=="hostPID" else 0), "invalid original Host or window")
        expected[key]=value
    observed, previous = set(), 0
    for row in rows:
        require(row["schema"] == 1 and str(UUID(row["nonce"])) == nonce and all(row[k]==v for k,v in expected.items()),
                "ordinary management observation changed process, window, image or nonce")
    for row in rows[:-1]:
        require(row["event"]=="ordinaryManagementRead" and row["windowIdentifier"]=="nearpane-main-window" and
                row["windowRole"]=="AXStandardWindow" and row["management"]=="module-management" and row["originalAX"] is True
                and all(type(t) in (int,float) and math.isfinite(t) for t in (row["start"],row["end"]))
                and previous < row["start"] <= row["end"], "original normal management page unavailable")
        previous = row["end"]
        x,y,width,height = rect(row["windowFrame"])
        for c in row["controls"]:
            module = c["module"]
            known_role = c["role"] in ("AXButton","AXCheckBox","AXSwitch") or (
                c["role"] == "AXLink" and c["identifier"] == "module-delete-"+module and c.get("pressActionAvailable") is True)
            require(module in IDS and c["identifier"] in {prefix+module for prefix in ("module-enabled-","module-download-","module-delete-")}
                    and known_role and c["exactAXHit"] is True,
                    "different module control or actual topmost AX receiver")
            verify_control_visibility(row,c)
            cx,cy,cw,ch = rect(c["frame"])
            require(x <= cx and y <= cy and cx+cw <= x+width and cy+ch <= y+height, "module control outside management window")
            observed.add(module)
    end=rows[-1]
    require(observed==IDS and end["event"]=="ordinaryManagementFinished" and end["ordinaryLaunch"] is True
            and type(end["readCount"]) is int and end["readCount"]==len(rows)-1
            and type(end["windowWrites"]) is int and end["windowWrites"]==0, "public management observation incomplete")
    for key in ("openingIdentity","closingIdentity"):
        witness=end[key]
        require(all(witness.get(k)==expected[k] for k in ("hostPID","hostBirth","hostCDHash","hostExecutable"))
                and witness["signingIdentifier"]==HOST and witness["team"]=="ZB9D4T66QB" and witness["command"]==executable,
                "kernel process, ordinary launch or live Developer ID changed")
    require(0 < end["openingIdentity"]["uptime"] <= rows[0]["start"] and rows[-2]["end"] <= end["closingIdentity"]["uptime"],
            "live ordinary process identity did not bracket the original management reads")
    return expected


def verify_inventory(inventory, info, catalog, package):
    app = package["app"]
    require(inventory_hash(inventory) == app["bundleTreeSHA256"] and
            inventory["Contents/MacOS/NearpaneHost"]["sha256"] == app["executableSHA256"]
            and inventory["Contents/Info.plist"] == {"sha256":digest(info),"byteCount":len(info)}
            and inventory["Contents/Resources/OfficialModules.json"] == {"sha256":digest(catalog),"byteCount":len(catalog)},
            "ordinary installed bundle tree, binary, metadata or catalog differs from the candidate")
    meta, directory = plistlib.loads(info), json.loads(catalog)
    require(meta["CFBundleIdentifier"] == HOST and meta["CFBundleShortVersionString"] == package["version"] and
            int(meta["CFBundleVersion"]) == directory["hostBuild"] == package["build"] and meta["NearpaneReleasePreset"]==package["version"]
            and meta["NearpaneSourceRevision"]==package["sourceRevision"] and meta["NearpaneSourceState"]=="clean"
            and directory["format"]==1 and directory["modules"]==package["modules"] and
            len(directory["modules"])==len(IDS) and {m["id"] for m in directory["modules"]}==IDS,
            "public roster or sealed source does not match the release")


def verify_management(packet,root,paths,package):
    require(set(packet) == {"kind","nonce","reads","inventory","catalog","info","closingSeal"} and packet["kind"]==FAMILY,
            "normal management receipt must identify only its own Host")
    nonce = str(UUID(packet["nonce"]))
    app = package["app"]
    inventory = json.loads(indexed(root,paths,packet["inventory"]).read_bytes())
    info = indexed(root,paths,packet["info"]).read_bytes()
    catalog = indexed(root,paths,packet["catalog"]).read_bytes()
    verify_inventory(inventory,info,catalog,package)
    stream = indexed(root,paths,packet["reads"])
    require(0 < stream.stat().st_size <= 4*1024*1024,"unbounded ordinary management trace")
    rows = [json.loads(line) for line in stream.read_bytes().splitlines()]
    host = verify_reads(rows,nonce,app["hostCDHash"])
    closed = json.loads(indexed(root,paths,packet["closingSeal"]).read_bytes())
    require(closed == {"nonce":nonce,"hostCDHash":host["hostCDHash"],"bundleTreeSHA256":app["bundleTreeSHA256"],
                       "hostPID":host["hostPID"],"hostBirth":host["hostBirth"],"window":host["window"],"catalogSHA256":digest(catalog)},
            "ordinary Host or installed tree changed after the actual reads")
    return {"kind":FAMILY,"host":host,"catalogIDs":sorted(IDS)}


def replay(root,package):
    from r4_sidebar_controls_evidence import sha
    index=json.loads((root/"management-index.json").read_bytes())
    paths=set()
    for item in index["evidence"]:
        name=item["path"]
        require(isinstance(name,str) and name not in paths and
                sha(indexed(root,{name},name))==item["sha256"], "changed or duplicate management attachment")
        paths.add(name)
    packet=json.loads(indexed(root,paths,index["raw"]).read_bytes())
    require(packet==index["preset"], "changed management receipt")
    return verify_management(packet,root,paths,package)


def run(args):
    from r4_sidebar_controls_evidence import sha
    sys.path.insert(0,str(HERE/"acceptance/independent-stage"))
    from signed_cohort import APP, candidate_app, live_identity, write
    from signed_sidebar_native import frozen_release

    candidate=args.candidate.resolve(strict=True)
    release=frozen_release(args.candidate_source,candidate)
    subject=release.qualification_subject(candidate)
    package=json.loads((candidate/"package-verification.json").read_bytes())
    if args.replay:
        return replay(args.replay.resolve(strict=True),package)
    app=candidate_app(getattr(args,"app",APP))
    output=args.output.absolute()
    output.mkdir(mode=0o700)
    def installed():
        release.bundle_signature(app,HOST,distribution=True)
        require(release.arm64_cdhash(app)==subject["hostCDHash"]==package["app"]["hostCDHash"],
                "installed management Host differs from the candidate")
        files=release.file_inventory(app)
        require(inventory_hash(files)==package["app"]["bundleTreeSHA256"],"different installed bundle tree")
        return files
    inventory=installed()
    nonce=str(uuid4())
    packet=dict(kind=FAMILY,nonce=nonce,reads="management-reads.jsonl",inventory="host-inventory.json",
                catalog="OfficialModules.json",info="Info.plist",closingSeal="closing-seal.json")
    write(output/packet["inventory"],inventory)
    for key,path in (("catalog","Contents/Resources/OfficialModules.json"),("info","Contents/Info.plist")):
        raw=(app/path).read_bytes()
        require(inventory[path]=={"sha256":digest(raw),"byteCount":len(raw)}, "installed input changed after opening seal")
        with (output/packet[key]).open("xb") as f: f.write(raw)
    with tempfile.TemporaryDirectory() as t:
        tool=Path(t)/"ManagementObserver"
        subprocess.run(["xcrun","swiftc","-parse-as-library",HERE/"acceptance/independent-stage/r4-sidebar-controls.swift","-o",tool],check=True)
        print("请先打开当前普通 Nearpane 的模块管理页。若列表滚动，依次露出三个模块的下载或启用控件。",flush=True)
        with (output/packet["reads"]).open("xb") as out,(output/"observer.stderr").open("xb") as err:
            subprocess.run([tool,"ordinary-management",nonce,subject["hostCDHash"],app],stdout=out,stderr=err,timeout=110,check=True)
    rows=[json.loads(line) for line in (output/packet["reads"]).read_bytes().splitlines()]
    host=verify_reads(rows,nonce,subject["hostCDHash"])
    closing=installed()
    born,_ = live_identity(host["hostPID"],app/"Contents/MacOS/NearpaneHost")
    require(closing==inventory and born==host["hostBirth"], "ordinary Host process or installation changed during observation")
    write(output/packet["closingSeal"],dict(nonce=nonce,hostCDHash=host["hostCDHash"],hostPID=host["hostPID"],
          hostBirth=host["hostBirth"],window=host["window"],bundleTreeSHA256=inventory_hash(closing),
          catalogSHA256=closing["Contents/Resources/OfficialModules.json"]["sha256"]))
    paths={v for k,v in packet.items() if k not in ("kind","nonce")}
    verify_management(packet,output,paths,package)
    name="management-preset.json"
    write(output/name,packet)
    paths.add(name)
    write(output/"management-index.json",dict(preset=packet,raw=name,evidence=[dict(path=p,sha256=sha(output/p)) for p in sorted(paths)]))


if __name__ == "__main__":
    os.umask(0o077)
    parser=argparse.ArgumentParser(description=__doc__)
    for key in ("candidate","candidate-source"):
        parser.add_argument("--"+key,type=Path,required=True)
    parser.add_argument("--app",type=Path,default=Path(CANON).parents[2],help="Actual signed candidate app; defaults to /Applications/Nearpane.app")
    destination=parser.add_mutually_exclusive_group(required=True)
    destination.add_argument("--output",type=Path,help="New private observation directory")
    destination.add_argument("--replay",type=Path,help="Existing indexed observation; never opens the Host")
    result=run(parser.parse_args())
    if result: print(json.dumps(result,sort_keys=True))
