#!/usr/bin/env python3
"""Inject the retained native camera entry only into a disposable CI worktree."""
import argparse,hashlib,json,os,shutil,subprocess
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('destination',type=Path);a=p.parse_args()
assert os.environ.get('GITHUB_ACTIONS')=='true','Disposable runner only'
src=a.source.resolve();dest=a.destination.resolve();here=Path(__file__).resolve().parent
assert not dest.exists()
subprocess.run(['git','worktree','add','--detach',str(dest),'HEAD'],cwd=src,check=True)
if (src/'.build').exists():shutil.move(str(src/'.build'),str(dest/'.build'))
relocated=[]
# Swift/Clang PCM caches embed absolute build paths. A cache restored from main
# cannot be moved to a disposable worktree and then consumed as compiled code.
# Retain verified package/dependency downloads; rebuild only incompatible output.
for name in ('native','app-native'):
    cache=dest/'.build'/name
    if not cache.is_dir():continue
    marker=cache/'film-native-build-location.txt'
    origin=marker.read_text().strip() if marker.exists() else ''
    if origin != str(cache):
        for entry in cache.iterdir():
            if entry.name in {'checkouts','repositories','artifacts'}:continue
            relocated.append(str(entry.relative_to(dest)))
            if entry.is_symlink() or entry.is_file():entry.unlink()
            elif entry.is_dir():shutil.rmtree(entry)
        marker.write_text(str(cache)+'\n')
modified=[]
def write(path,text,scope='capture-only'):
    target=dest/path;target.parent.mkdir(parents=True,exist_ok=True)
    old=target.read_bytes() if target.exists() else None;target.write_text(text)
    modified.append({'path':path,'scope':scope,'beforeSHA256':hashlib.sha256(old).hexdigest() if old else None,'afterSHA256':hashlib.sha256(target.read_bytes()).hexdigest()})
write('Sources/NearpaneUI/FilmDualCards.swift',(here/'FilmDualCards.swift').read_text())
write('Products/LyricTile/Sources/LyricUI/FilmLocalImport.swift','''import Foundation
public extension LyricAppModel {
    func filmImportLocalLyrics(_ url:URL) -> Bool {
        guard let selection=snapshot.selection else { return false }
        importLyrics(from:url,for:selection)
        return true
    }
}
''')
path='Sources/NearpaneHost/NearpaneApp.swift';text=(dest/path).read_text()
text=text.replace('import NearpaneUI\n','import NearpaneUI\nimport LyricUI\nimport LyricPlayback\n',1)
marker='    func renderSettingsReadback(_ session: NativeAcceptanceSession) async throws {\n        #if DEBUG\n'
assert text.count(marker)==1
text=text.replace(marker,marker+'        if ProcessInfo.processInfo.environment["FILM_V5_CAPTURE"] == "1" {\n            try await filmV5HostScene(session)\n            return\n        }\n')
marker='    private func renderHiddenSettings(_ window: NSWindow, to url: URL) async throws {'
assert text.count(marker)==1
text=text.replace(marker,'    #if DEBUG\n'+(here/'FilmHostScene.swift.inc').read_text()+'    #endif\n\n'+marker)
write(path,text)
path='Products/LyricTile/Sources/CPlayerBridge/CPlayerBridge.m';text=(dest/path).read_text()
marker='                            id raw = [art valueForKey:@"rawData"];\n'
assert text.count(marker)==1
fix='                            if ([raw isKindOfClass:SBObject.class]) raw = [raw get];\n                            if ([raw isKindOfClass:NSAppleEventDescriptor.class]) raw = [(NSAppleEventDescriptor *)raw data];\n'
assert fix not in text
write(path,text.replace(marker,marker+fix),'Unreleased real artwork descriptor fix previously proved on actual Music; original 8 MiB and track identity guards unchanged')
out=src/'build/film-v5';out.mkdir(parents=True,exist_ok=True)
(out/'isolated-source-manifest.json').write_text(json.dumps({'sourceCommit':subprocess.check_output(['git','rev-parse','HEAD'],cwd=src,text=True).strip(),'productBaseline':'e8745fb17b6c316d83f7c5cdfa5e5b9a620499c5','worktree':str(dest),'productionCheckoutModified':False,'adaptations':modified,'incompatibleRelocatedBuildOutputsRemoved':relocated,'realPlayback':True,'fakeSnapshots':False,'syntheticScreenshots':False,'productAttachmentExecutor':True,'userMessagesSent':False,'geometry':'native width280; lyrics actual height; tray actual LayoutComposer/rowCount76 or144; current production surfaceCard; no scaleEffect'},indent=2)+'\n')
