#!/usr/bin/env python3
"""Build one clean current project package, not stacked historical versions."""
import argparse,hashlib,json,shutil,zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SOURCES=["audio_utils.py","film_style_v5.py","render_camera_v5.py","render_film_v5.py","build_audio_v5.py","align_native_audio_v5.py","create_reading_document_v5.py","export_frames_v5.py","finalize_metadata_v5.py","verify_video.py","package_v5.py","synthesize_voice_v4.py","download_voice_v4.py"]
DOCS=["ACCEPTANCE.md","HOLDSNOW-FILM-LANGUAGE.md","REVISION-SCOPE.json","NATIVE-CAPTURE-PLAN-V5.md","NARRATION.md","RENDERING.md","NATIVE-EVIDENCE-V5.json","FINAL-VIDEO-QA.json","FINAL-COLOR-METADATA.json","FINAL-AUDIO-CONTINUITY.json","CLOSING-MIX-ASR.json","MUSIC-ONLY-PICTURE-CHECK.json","DELIVERY-INDEX.json"]
def make(destination):
 out=Path(destination);out.mkdir(parents=True,exist_ok=True)
 dest=out/"Nearpane-v5-Chinese-Production-Project"
 if dest.exists():shutil.rmtree(dest)
 dest.mkdir()
 def copy(rel):
  p=ROOT/rel;q=dest/rel
  if not p.exists():raise FileNotFoundError(p)
  q.parent.mkdir(parents=True,exist_ok=True)
  if p.is_dir():shutil.copytree(p,q,ignore=shutil.ignore_patterns("__pycache__","*.pyc"),dirs_exist_ok=True)
  else:shutil.copy2(p,q)
 for name in ["README.md","requirements.txt",".gitignore"]:copy(name)
 for name in SOURCES:copy("src/"+name)
 for name in DOCS:copy("docs/"+name)
 for name in ["film-zh-v5.json","core-proof-v5.json","narration-zh.json"]:copy("config/"+name)
 for name in ["licenses","assets/fonts","assets/environment","assets/music-source","assets/workspace/fonts","assets/audio/narration/raw","assets/audio/narration/processed","assets/audio/v5"]:copy(name)
 for name in ["weekend-plan-zh.pdf","weekend-plan-page2-zh.pdf","weekend-plan-preview-1.png","weekend-plan-preview-2.png","weekend-plan-preview-3.png"]:copy("assets/workspace/"+name)
 cfg=json.loads((ROOT/"config/film-zh-v5.json").read_text())
 native_dirs=sorted({str(Path(s["file"]).parent) for s in cfg["scenes"]})
 for name in native_dirs:copy(name)
 if (ROOT/"assets/native/v5").exists() and "assets/native/v5" not in native_dirs:copy("assets/native/v5")
 # Only the source music provenance remains; the old36/39-second mastered edit is obsolete.
 stale=dest/"assets/music-source/edits"
 if stale.exists():shutil.rmtree(stale)
 manifest=[]
 for p in sorted(dest.rglob("*")):
  if p.is_file():manifest.append({"path":p.relative_to(dest).as_posix(),"bytes":p.stat().st_size,"sha256":hashlib.sha256(p.read_bytes()).hexdigest()})
 (dest/"ASSET-MANIFEST.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n")
 archive=out/(dest.name+".zip")
 with zipfile.ZipFile(archive,"w",compression=zipfile.ZIP_DEFLATED,compresslevel=3) as z:
  for p in sorted(dest.rglob("*")):
   if p.is_file():z.write(p,p.relative_to(out))
 print(json.dumps({"file":str(archive.resolve()),"bytes":archive.stat().st_size,"sha256":hashlib.sha256(archive.read_bytes()).hexdigest(),"files":len(manifest)+1},indent=2))
if __name__=="__main__":
 p=argparse.ArgumentParser();p.add_argument("destination");a=p.parse_args();make(a.destination)
