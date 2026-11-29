#!/usr/bin/env python3
"""Package exactly the current film and required sources; exclude old revisions."""
import argparse,hashlib,json,shutil,zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SOURCES=['audio_utils.py','film_style_v6.py','render_camera_v6.py','render_film_v6.py','build_audio_v6.py','align_native_audio_v6.py','create_reading_document_v5.py','export_frames_v6.py','export_core_v6.py','verify_video.py','package_v6.py']
DOCS=['ACCEPTANCE.md','HOLDSNOW-FILM-LANGUAGE.md','PLAYER-COMPATIBILITY.json','NATIVE-EVIDENCE-V6.json','NATIVE-AUDIO-ALIGNMENT-A.json','NATIVE-AUDIO-ALIGNMENT-B.json','NATIVE-AUDIO-ALIGNMENT-D.json','MINIMAL-PRODUCT-FOLLOWUP.md','INTRO-COPY.srt','RENDERING.md','FINAL-VIDEO-QA.json','FINAL-AUDIO-QA.json','DELIVERY-INDEX.json']
LICENSES=['Inter-LICENSE.txt','NotoSansCJK-LICENSE.txt','RIGHTS_LEDGER.json','PUBLISHING_CREDITS.txt','ICON-SOURCES.json']

def package(destination):
    out=Path(destination);out.mkdir(parents=True,exist_ok=True);dest=out/'Nearpane-v6-Chinese-Production-Project'
    if dest.exists():shutil.rmtree(dest)
    dest.mkdir()
    def copy(rel):
        p=ROOT/rel;q=dest/rel
        if not p.exists():raise FileNotFoundError(p)
        q.parent.mkdir(parents=True,exist_ok=True)
        if p.is_dir():shutil.copytree(p,q,dirs_exist_ok=True,ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
        else:shutil.copy2(p,q)
    for rel in ['README.md','requirements.txt','.gitignore','capture']:copy(rel)
    for n in SOURCES:copy('src/'+n)
    for n in DOCS:copy('docs/'+n)
    for n in LICENSES:copy('licenses/'+n)
    for n in ['film-zh-v6.json','core-proof-v6.json','players-v6.json']:copy('config/'+n)
    for rel in ['assets/fonts','assets/environment','assets/brand','assets/player-icons','assets/audio/v6','assets/music-source/candidates','assets/music-source/evidence','assets/music-source/lyrics','assets/workspace/fonts']:copy(rel)
    for n in ['weekend-plan-zh.pdf','weekend-plan-page2-zh.pdf','weekend-plan-preview-1.png','weekend-plan-preview-2.png','weekend-plan-preview-3.png']:copy('assets/workspace/'+n)
    cfg=json.loads((ROOT/'config/film-zh-v6.json').read_text())
    for rel in sorted({str(Path(s['file']).parent)for s in cfg['scenes']}):copy(rel)
    for rel in cfg.get('extra_native_evidence',[]):copy(rel)
    manifest=[]
    for p in sorted(dest.rglob('*')):
        if p.is_file():manifest.append({'path':p.relative_to(dest).as_posix(),'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()})
    (dest/'ASSET-MANIFEST.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    archive=out/(dest.name+'.zip')
    with zipfile.ZipFile(archive,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=3)as z:
        for p in sorted(dest.rglob('*')):
            if p.is_file():z.write(p,p.relative_to(out))
    print(json.dumps({'file':str(archive.resolve()),'files':len(manifest)+1,'bytes':archive.stat().st_size,'sha256':hashlib.sha256(archive.read_bytes()).hexdigest()},indent=2))

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('destination');package(p.parse_args().destination)
