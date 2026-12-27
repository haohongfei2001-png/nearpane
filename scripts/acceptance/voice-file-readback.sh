#!/bin/bash
# After scripts/dev test. File input only. Use installed models without downloading weights.
# --professional auto|apple|qwen-small|sherpa RESULT.json runs six cold files with independent reopen.
if [[ $# != 0 ]]; then
    [[ $# == 3 && "$1" == --professional && "$2" =~ ^(auto|apple|qwen-small|sherpa)$ ]] || exit 2
    export NEARPANE_OFFLINE=1
fi
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
d=$(mktemp -d "$root/.build/voice-files.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
app="$d/VoiceCheck.app"; bin="$app/Contents/MacOS/VoiceCheck"; b="$PWD/.build/native/debug"
pin=$(python3 -c 'import json; print(json.load(open("Dependencies/domains.lock.json"))["domains"]["saytile"]["commit"])')
src=$(find .build/domain-cache-v1 -path "*/$pin*/Sources/SaytileKit" -type d -print -quit)
test -n "$src"
python3 -B scripts/prepare-saytile-runtime.py "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$d/files"
if ! test -d "$app/Contents/Resources/LocalASR"; then cp -R "$src/Resources/LocalASR" "$app/Contents/Resources/LocalASR"; fi
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.holdsnow.nearpane.voice-file-check</string><key>CFBundleExecutable</key><string>VoiceCheck</string><key>CFBundleVersion</key><string>1</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
EOF
if [[ -f "$b/NearpaneVoice.o" ]]; then
 # Swift Build can compile just NearpaneVoice. Use all six objects from the
 # same build, never combine its modules with SwiftPM's per-file objects.
 modules="$b"
 audio_map="$PWD/.build/native/out/Intermediates.noindex/GeneratedModuleMaps/CAudio.modulemap"
 printf '%s\n' "$b"/{NearpaneVoice,NearpaneCore,WindowGeometryCore,CAudio,SaytileKit,SaytileVoiceUI}.o > "$d/objects"
else
 modules="$b/Modules"
 audio_map="$b/CAudio.build/module.modulemap"
 grep -E '/(NearpaneVoice|NearpaneCore|WindowGeometryCore|CAudio|SaytileKit|SaytileVoiceUI)\.build/' "$b/NearpaneHost.product/Objects.LinkFileList" > "$d/objects"
fi
source_args=("$root/scripts/acceptance/voice-file-readback.swift")
if [[ $# == 3 ]]; then
 source_args=(-D P4_LOCAL_RUNNER "$root/Tests/NearpaneVoiceTests/LocalFileProcessTests.swift")
fi
swiftc -swift-version 6 -parse-as-library -target arm64-apple-macosx26.0 -I "$modules" -Xcc "-fmodule-map-file=$audio_map" -I "$src/../CSQLite" "${source_args[@]}" -Xlinker -filelist -Xlinker "$d/objects" -lc++ -lsqlite3 -o "$bin"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if [[ $# == 3 ]]; then
 PYTHONPATH="$root/scripts/acceptance/native-spaces" python3 -B - "$bin" "$2" "$3" <<'PYRUN'
from importlib import import_module
from pathlib import Path
import sys
status=import_module("p4-file-corpus").run(Path(sys.argv[3]).resolve(), professional=True,
                                           runner=Path(sys.argv[1]), model=sys.argv[2])
print(status)
if status["journalReopen"]!="PASS" or status["onsetPCM"]!="PASS" or status["wholePCMByteIdenticalCases"]!=6:
    sys.exit(1)
if status["distinctColdProcesses"]!=12 or status["actualASRScored"]!=6:
    sys.exit(2)
if status["professionalFacts"]["allFactsMatchedCases"]!=6:
    sys.exit(1)
PYRUN
 exit
fi
cd "$d/files"
i=0
for phrase in '今天测试语音' '窗外正在下雨' '蓝色雨伞放在门口' '周五下班前去取照片，下次去海边，记得带上那台旧相机，再多带一卷胶片。'; do
 i=$((i+1))
 printf %s "$phrase" > "$i.txt"
 /usr/bin/say -v Tingting -r 165 -o "$i.wav" --file-format=WAVE --data-format=LEI16@16000 "$phrase"
done
python3 - <<'PY'
import wave
with wave.open('0.wav','wb') as w:
 w.setparams((1,2,16000,0,'NONE','not compressed'))
 w.writeframes(bytes(16000*2*3))
open('0.txt','w').close()
PY
"$bin" 0.wav 1.wav 2.wav 3.wav 4.wav

export PYTHONPATH="$root/scripts/acceptance/native-spaces"
python3 -B - <<'PY'
from voice_matrix import add_noise
from pathlib import Path
import wave,shutil
for i in range(1,4):
 for ext in ['txt','wav']: shutil.copyfile(f'{i}.{ext}',f'noise{i}.{ext}')
 add_noise(Path(f'noise{i}.wav'),i+2)
def read(n):
 with wave.open(str(n)+'.wav','rb') as f:return f.readframes(f.getnframes())
def make(name,ids,gap):
 data=bytes(gap*32).join(read(n) for n in ids)
 with wave.open(name+'.wav','wb') as f:
  f.setparams((1,2,16000,0,'NONE','not compressed')); f.writeframes(data)
 Path(name+'.txt').write_text(''.join(Path(f'{n}.txt').read_text() for n in ids))
make("silence",[0]*10,0)
make("pause",[1,2,3],2300)
make("long",[4,1,2,3,4,2,1],80)
PY
../VoiceCheck.app/Contents/MacOS/VoiceCheck noise1.wav noise2.wav noise3.wav pause.wav long.wav silence.wav
