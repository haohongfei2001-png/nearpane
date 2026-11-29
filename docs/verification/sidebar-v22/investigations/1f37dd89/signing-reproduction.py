import hashlib,json,plistlib,subprocess,tempfile,zipfile
from pathlib import Path
r=Path(tempfile.mkdtemp(prefix="nearpane-signing-inspection-"))
artifact=r/"artifact.zip"
with artifact.open("wb") as out:
 subprocess.run(["gh","api","repos/haohongfei2001-png/nearpane/actions/artifacts/15305520371/zip"],stdout=out,stderr=subprocess.PIPE,check=True)
assert hashlib.sha256(artifact.read_bytes()).hexdigest()=="d4b86f65f525633388e5553671b647add6504ac52a0f21d0b90ef473b4b63b1d"
with zipfile.ZipFile(artifact) as z:
 name=next(n for n in z.namelist() if n.endswith("Nearpane-quick-notes-candidate.zip"))
 raw=z.read(name)
assert hashlib.sha256(raw).hexdigest()=="605216fa538263920e05111438a9606f0d266ce4fb6ca5c000037e59893741e4"
bundlezip=r/"candidate.zip";bundlezip.write_bytes(raw)
subprocess.run(["ditto","-x","-k",str(bundlezip),str(r/"source")],check=True)
source=r/"source/Nearpane.app"
def hashes(app):
 values=plistlib.loads((app/"Contents/Info.plist").read_bytes())
 files={key:hashlib.sha256((app/"Contents/Helpers"/name).read_bytes()).hexdigest() for key,name in [
 ("NearpaneDesktopReaderSHA256","NearpaneDesktopReader"),("NearpaneSpaceActionSHA256","NearpaneSpaceAction"),
 ("NearpaneOrdinaryWindowControllerSHA256","NearpaneOrdinaryWindowController")] if (app/"Contents/Helpers"/name).exists()}
 return {"actual":files,"expected":{k:values.get(k) for k in files},"matches":{k:values.get(k)==v for k,v in files.items()}}
result={"scope":"Signing-only reproduction; no application launched; no TCC/system changes","artifact":15305520371,
 "source":hashes(source),"variants":{}}
for variant in ["deep","outer-only"]:
 app=r/variant/"Nearpane.app";app.parent.mkdir()
 subprocess.run(["ditto",str(source),str(app)],check=True)
 info=app/"Contents/Info.plist";v=plistlib.loads(info.read_bytes());v["CFBundleIdentifier"]="com.holdsnow.nearpane.alpha";v["NearpaneUnifiedWorkbenchCommit"]="5b0c60a26ac50d2bcd94790616770d92f8447339";info.write_bytes(plistlib.dumps(v))
 args=["/usr/bin/codesign","--force"]+(["--deep"] if variant=="deep" else [])+["--sign","-",str(app)]
 signed=subprocess.run(args,capture_output=True,text=True)
 check=subprocess.run(["/usr/bin/codesign","--verify","--strict","--deep",str(app)],capture_output=True,text=True)
 result["variants"][variant]={"signExit":signed.returncode,"verifyExit":check.returncode,"signError":signed.stderr[-1200:] if signed.returncode else "", "verifyError":check.stderr[-1200:] if check.returncode else "",**hashes(app)}
output=r/"result.json";output.write_text(json.dumps(result,indent=2)+"\n")
print(json.dumps({"result":result,"resultPath":str(output)}))
