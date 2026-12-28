#!/usr/bin/env python3
"""Run actual Saytile file ingestion in six cold processes and reopen each journal in another process.

--professional uses three richer synthetic utterances in clean and noisy conditions.
This direct SwiftPM check uses Apple Speech. After scripts/dev test, compare other
installed engines with scripts/acceptance/voice-file-readback.sh --professional auto RESULT.json.
No physical audio device, network model, account, or real user recording is used.
"""
from array import array
import argparse
import collections
import difflib
import hashlib
import importlib
import json
import math
import os
import re
from pathlib import Path
import subprocess
import tempfile
import unicodedata
import wave

cold=importlib.import_module("r4-voice-cold")
from voice_matrix import add_noise
ROOT=Path(__file__).resolve().parents[3]


# Separately score key facts so a fluent transcript with a wrong amount, ID,
# technical term, or file type is not mistaken for a successful work utterance.
# Explicit spoken/written equivalences apply to key facts only; never to CER.
PROFESSIONAL = (
    {"phrase": "请核对编号 A 一七二，金额三千零二十五元五角。",
     "facts": {"编号": ("A172", "A一七二"),
               "金额": ("三千零二十五元五角", "3025元5角", "3025.5元", "3025.50元",
                       "3,025.5元", "3,025.50元")}},
    {"phrase": "南开大学的粒子物理论文使用蒙特卡洛积分和威尔逊系数。",
     "facts": {"机构": ("南开大学",), "术语一": ("蒙特卡洛积分",), "术语二": ("威尔逊系数",)}},
    {"phrase": "请把 Swift 代码和 PDF 报告备份，然后确认提交。",
     "facts": {"开发语言": ("Swift",), "文件格式": ("PDF",), "操作": ("备份",)}},
)


def fact_text(value):
    return "".join(c for c in unicodedata.normalize("NFKC", value).casefold()
                   if not c.isspace())


def contains_fact(text, candidate):
    text, candidate = fact_text(text), fact_text(candidate)
    # Avoid accepting A172 inside AA172/A1720 or 3025.5 inside 13025.5.
    # Preserve decimal dots and commas rather than normalizing them away.
    digits = "0-9零〇一二两三四五六七八九十百千万亿兆壹贰叁肆伍陆柒捌玖拾佰仟萬億"
    numeral = lambda c: bool(re.fullmatch("[" + digits + "]", c))
    if not candidate:
        return False
    left = right = ""
    pattern = re.escape(candidate)
    # Only expand a declared whole yuan + single jiao spelling. Do not strip
    # arbitrary commas, infer units or round an amount to the target value.
    amount = re.fullmatch(r"([1-9][0-9]*)元([1-9])角", candidate)
    if amount:
        yuan, jiao = amount.groups()
        grouped = format(int(yuan), ",")
        pattern = f"(?:{yuan}|{grouped})元[{jiao}{'零一二三四五六七八九'[int(jiao)]}]角"
    if numeral(candidate[0]):
        # A clause comma can separate a label from the amount. A comma
        # following a digit, sign or separator can still be part of a number.
        left = "(?<![" + digits + "a-z.+负負−-])(?<![" + digits + ".,+负負−-],)"
    elif candidate[0].isascii() and candidate[0].isalnum():
        left = r"(?<![a-z0-9])"
    if numeral(candidate[-1]):
        right = "(?![" + digits + "a-z]|[.,/-][0-9])"
    elif candidate[-1].isascii() and candidate[-1].isalnum():
        right = r"(?![a-z0-9])"
    elif candidate[-1] in "元角分" and numeral(candidate[0]):
        right = "(?![" + digits + "]+[元角分])"
    # This is a lexical check, not proof of sentence meaning. Direct negation
    # cannot count as a match even if the original word remains intact.
    for match in re.finditer(left + pattern + right, text):
        if not re.search(r"(?:不是|并非|禁止|不要|不用|无需|不得|不可|勿|不|别|未)(?:再|进行)?,?$", text[:match.start()]):
            return True
    return False


def synthetic_differences(expected, actual):
    """Normalized text edits only for the fixed, generated file corpus."""
    return [{"expectedRange": [i, j], "heard": actual[k:l][:32]}
            for op, i, j, k, l in difflib.SequenceMatcher(None, expected, actual, autojunk=False).get_opcodes()
            if op != "equal"]


def professional_score(item, actual):
    expected = item["phrase"]
    wanted, heard = cold.normalized(expected), cold.normalized(actual)
    raw_wanted, raw_heard = fact_text(expected), fact_text(actual)
    distance = cold.character_distance(wanted, heard)
    strict = cold.character_distance(raw_wanted, raw_heard)
    facts = {name: any(contains_fact(actual, alternative) for alternative in alternatives)
             for name, alternatives in item["facts"].items()}
    # Record punctuation as its own sequence, not as a claim that it is correctly
    # placed. The strict edit rate also includes punctuation and numeric rendering.
    def punctuation(value):
        # Written decimal/thousands separators belong to number rendering,
        # not sentence punctuation. Do not penalize accepted Arabic notation
        # when scoring the sequence of sentence punctuation.
        return "".join(c for i,c in enumerate(value)
                       if unicodedata.category(c).startswith("P")
                       and not (c in ".,"
                                and 0 < i < len(value)-1
                                and value[i-1].isdigit() and value[i+1].isdigit()))
    return {"contentCER": distance / len(wanted) if wanted else None,
            "syntheticEdits": synthetic_differences(raw_wanted, raw_heard),
            "strictCER": strict / len(raw_wanted) if raw_wanted else None,
            "characterEdits": distance, "facts": facts, "allFactsMatch": all(facts.values()),
            "punctuationSequenceMatches": punctuation(raw_wanted) == punctuation(raw_heard),
            "rawTextSHA256": hashlib.sha256(actual.encode()).hexdigest()}


def selected_cases(professional):
    if not professional:
        return importlib.import_module("voice_matrix").schedule(cold.PHRASES)[:6]
    return [dict(item, condition=condition) for item in PROFESSIONAL
            for condition in ("clean", "noise10dB")]


def pcm(path):
    with wave.open(str(path),"rb") as file:
        if (file.getsampwidth(),file.getframerate(),file.getnchannels())!=(2,16000,1):raise ValueError("unexpected corpus format")
        return array("h",file.readframes(file.getnframes()))


def first_voicing(reference):
    for i in range(0,len(reference)-159,160):
        frame=reference[i:i+160]
        if sum(x*x for x in frame)>=160*400*400 and max(map(abs,frame))>1100:return i
    return None


def alignment(source, saved, first):
    if first is None or len(source)<4000 or len(saved)<3000: return {"status":"UNKNOWN","reason":"shortOrSilentSignal"}
    # Input is digital file PCM; sign-run anchors permit the near-zero rounding from float32 conversion.
    src=bytes(x>0 for x in source);cap=bytes(x>0 for x in saved); votes=collections.Counter()
    for k in range(128,len(src)-128,241):
        token=src[k:k+96]
        if len(set(token))!=2:continue
        j=cap.find(token)
        if j>=0 and cap.find(token,j+1)<0:votes[j-k]+=1
    ranking=votes.most_common(2)
    if not ranking or ranking[0][1]<3 or (len(ranking)>1 and ranking[0][1]<=ranking[1][1]*2):
        return {"status":"UNKNOWN","reason":"noUniqueInputToJournalAlignment"}
    offset,anchors=ranking[0]
    start=first+offset
    result=dict(offsetFrames=offset,uniqueAnchors=anchors,firstCleanVoicingFrame=first,firstVoicingInJournal=start)
    if start<0: return dict(result,status="FAIL",reason="journalBeginsAfterFirstVoicedBlock")
    n=min(2400,len(source)-first,len(saved)-start)
    if n<1600:return dict(result,status="UNKNOWN",reason="insufficientOnsetCoverage")
    a,b=source[first:first+n],saved[start:start+n]
    denom=math.sqrt(sum(x*x for x in a)*sum(y*y for y in b))
    corr=sum(x*y for x,y in zip(a,b))/denom if denom else 0
    return dict(result,status="PASS" if corr>=.98 else "UNKNOWN",onsetCosine=round(corr,7),onsetSamplesCompared=n)


def whole_pcm(source, saved):
    length=min(len(source),len(saved))
    difference=[abs(source[i]-saved[i]) for i in range(length)]
    first=next((i for i,value in enumerate(source) if abs(value)>32),None)
    recorded=next((i for i,value in enumerate(saved) if abs(value)>32),None)
    return dict(sourceFrames=len(source),savedFrames=len(saved),sourceSHA256=hashlib.sha256(source.tobytes()).hexdigest(),
                savedSHA256=hashlib.sha256(saved.tobytes()).hexdigest(),firstSignalSource=first,firstSignalSaved=recorded,
                first320SamplesMaxDelta=max(difference[:320],default=None),maxDeltaAcrossOverlap=max(difference,default=None),
                samplesBeyondOnePCMUnit=sum(delta>1 for delta in difference),
                identical=len(source)==len(saved) and length>0 and not any(difference))


def subprocess_case(folder,phase,runner,model):
    env={**os.environ,"NEARPANE_OFFLINE":"1","NEARPANE_P4_FILE_PHASE":phase,
         "NEARPANE_P4_FILE_CASE":str(folder),"NEARPANE_P4_MODEL":model}
    command=[str(runner)] if runner else ["bash","scripts/test.sh","--skip-build","--filter","coldFileJournalAndIndependentReopen"]
    p=subprocess.run(command,cwd=ROOT,
                     env=env,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=110)
    path=folder/(phase+".json")
    if p.returncode or not path.is_file():
        reason = f"isolated {phase} process returned {p.returncode}"
        if runner and phase == "record" and p.returncode and path.is_file() and not path.is_symlink():
            # An incomplete record is never a successful sample. Only the
            # runner's bounded diagnostic fields may enter the public report.
            failure = json.loads(path.read_bytes())
            if isinstance(failure, dict) and failure.get("failureStage") in ("resolve", "selection", "replay"):
                reason += " at " + failure["failureStage"]
                route = failure.get("route")
                if route in ("apple", "qwen-small", "sherpa"):
                    reason += f" selected={route}"
                for key in ("appleDefaultSupported", "appleDefaultInstalled"):
                    if isinstance(failure.get(key), bool):
                        reason += f" {key}={failure[key]}"
        raise ValueError(reason)
    return json.loads(path.read_bytes())


def verify_source(digest, write, reopen, model):
    if write["sourceSHA256"] != digest or reopen["sourceSHA256"] != digest:
        raise ValueError("source changed between generation, record and reopen")
    route=write["route"]
    if route=="recordOnly" and model=="apple" and not write["appleDefaultInstalled"]:
        return
    if route not in ("apple", "qwen-small", "sherpa") or model not in ("auto", route):
        raise ValueError("requested local model did not handle this case")


def run(output, professional=False, runner=None, model="apple"):
    os.umask(0o077)
    out={"case":("six fresh file cases with three professional utterances and independent reopen" if professional else
                 "six fresh Saytile file processes, six independent store reopen processes, three unprimed Mandarin phrases"),
         "corpus":"professional-v1" if professional else "short-mandarin-v1",
         "requestedModel":model,"physicalAudioDevices":0,"paidAPICalls":0,"modelInstallRequests":0,"installedHost":"NOT_RUN","cases":[]}
    if professional:
        out["scoring"] = "professional-facts-v2"
    output.parent.mkdir(parents=True,exist_ok=True)
    with output.open("x") as fp: json.dump(out,fp)
    def persist():
        with tempfile.NamedTemporaryFile("w", dir=output.parent, delete=False) as tmp:
            json.dump(out, tmp, ensure_ascii=False, indent=2)
            tmp.write("\n")
        os.replace(tmp.name, output)
    if runner is None:
        build_env={**os.environ,"NEARPANE_OFFLINE":"1"}
        build_env.pop("NEARPANE_P4_FILE_CASE",None);build_env.pop("NEARPANE_P4_FILE_PHASE",None)
        # Rebuild this checkout's pinned domain and tests before asking SwiftPM to launch fresh processes with --skip-build.
        build=subprocess.run(["bash","scripts/test.sh","--filter","coldFileJournalAndIndependentReopen"],cwd=ROOT,env=build_env,
                             stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=360)
        out["buildExit"]=build.returncode
        if build.returncode:
            out["status"]={"journalReopen":"BLOCKED","onsetPCM":"NOT_RUN","actualASRScored":0};persist();return
    with tempfile.TemporaryDirectory(prefix="nearpane-p4-corpus.",dir="/private/tmp") as tmp:
        root=Path(tmp).resolve()
        for n,item in enumerate(selected_cases(professional)):
            folder=root/f"case-{n}";folder.mkdir(mode=0o700);source=folder/"stimulus.wav"
            row=dict(phrase=item["phrase"],condition=item["condition"],order=n+1,utteranceAccuracy="NOT_RUN",journal="UNKNOWN")
            out["cases"].append(row)
            try:
                row["cleanSource"]=cold.make_stimulus(source,item["phrase"])
                clean=pcm(source);onset=first_voicing(clean)
                if item["condition"]=="noise10dB":row["noise"]=add_noise(source,n+1)
                original=pcm(source)
                write=subprocess_case(folder,"record",runner,model)
                reopen=subprocess_case(folder,"reopen",runner,model)
                verify_source(row.get("noise", row["cleanSource"])["sha256"],write,reopen,model)
                row.update(recordPID=write["actualProcessID"],reopenPID=reopen["actualProcessID"],sourceSHA256=write["sourceSHA256"],
                           route=write["route"],appleDefaultInstalled=write["appleDefaultInstalled"])
                if row["recordPID"]==row["reopenPID"] or write["recordings"]!=reopen["recordings"] or len(write["recordings"])!=1:
                    raise ValueError("different cold/reopen process and exact one-row durable identity required")
                rec=write["recordings"][0];saved=array("h");aggregate=hashlib.sha256()
                for chunk in rec["chunks"]:
                    rel=Path(chunk["relative"])
                    if rel.is_absolute() or rel.parts[0]!=rec["id"] or len(rel.parts)!=2 or rel.suffix!=".wav":raise ValueError("outside synthetic journal")
                    path=folder/"voice/Audio"/rel
                    if path.resolve()!=path or not path.is_file():raise ValueError("synthetic WAV not an independent regular readback")
                    aggregate.update(path.read_bytes()); saved.extend(pcm(path))
                if len(saved)!=rec["frames"] or aggregate.hexdigest()!=rec.get("audioSHA256"):raise ValueError("reopened WAV bytes or frames mismatch")
                row.update(journal="PASS",recordingID=rec["id"],journalSHA256=rec["audioSHA256"],state=rec["state"],frames=rec["frames"],
                           recognitionState=rec["recognitionState"],onset=alignment(original,saved,onset),pcm=whole_pcm(original,saved))
                if rec["state"]=="final" and rec.get("preferredFinalID") and rec.get("finalSHA256"):
                    actual=rec["textForFixtureScoring"]
                    if hashlib.sha256(actual.encode()).hexdigest()!=rec["finalSHA256"]:raise ValueError("final hash differs from reopened preferred text")
                    if professional:
                        row["professionalComparison"]=professional_score(item,actual)
                        # This measures important facts, not perfect transcription.
                        # CER and punctuation remain independently reportable.
                        row["utteranceAccuracy"]="PASS" if row["professionalComparison"]["allFactsMatch"] else "FAIL"
                    else:
                        row["finalComparison"]=cold.compare(item["phrase"],actual)
                        row["utteranceAccuracy"]="PASS" if cold.normalized(actual)==cold.normalized(item["phrase"]) else "FAIL"
                elif row["route"]=="recordOnly":row["utteranceAccuracy"]="BLOCKED_DEFAULT_MODEL_NOT_INSTALLED"
                elif rec["recognitionState"]=="failed":row["utteranceAccuracy"]="RECOGNITION_FAILED"
                else:row["utteranceAccuracy"]="UNKNOWN_NO_PREFERRED_FINAL"
            except (ValueError,KeyError,OSError,subprocess.SubprocessError) as exc:
                row["reason"]=str(exc)[:160]
            persist()
    onsets=[x.get("onset",{}).get("status") for x in out["cases"]]
    all_processes=[x.get(key) for x in out["cases"] for key in ("recordPID","reopenPID")]
    out["status"]={"journalReopen":"PASS" if all(x["journal"]=="PASS" for x in out["cases"]) else "UNKNOWN",
                   "onsetPCM":"FAIL" if "FAIL" in onsets else "PASS" if all(s=="PASS" for s in onsets) else "UNKNOWN",
                   "distinctColdProcesses":len({p for p in all_processes if p}),
                   "wholePCMByteIdenticalCases":sum(x.get("pcm",{}).get("identical",False) for x in out["cases"]),
                   "failedRecognitions":sum(x["utteranceAccuracy"]=="RECOGNITION_FAILED" for x in out["cases"]),
                   "actualASRScored":sum(x["utteranceAccuracy"] in ("PASS","FAIL") for x in out["cases"])}
    if professional:
        scored=[x["professionalComparison"] for x in out["cases"] if "professionalComparison" in x]
        out["status"]["professionalFacts"]={
            "scoredCases":len(scored),
            "allFactsMatchedCases":sum(x["allFactsMatch"] for x in scored),
            "matchedFacts":sum(sum(x["facts"].values()) for x in scored),
            "totalFactsScored":sum(len(x["facts"]) for x in scored),
            "punctuationSequenceMatchCases":sum(x["punctuationSequenceMatches"] for x in scored),
        }
    persist()
    return out["status"]


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path)
    parser.add_argument("--professional",action="store_true",help="score synthetic professional terminology, numbers and mixed languages")
    args=parser.parse_args()
    run(args.output.resolve(),args.professional)
