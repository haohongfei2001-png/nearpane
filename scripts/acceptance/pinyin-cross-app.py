#!/usr/bin/env python3
"""Independent cross-application Pinyin follow-up to the immutable Stable probe.

Run only AFTER the original probe's PASS on the exact same ad-hoc candidate
in a disposable GitHub-hosted macOS job. It verifies the pinned original input
blobs and their existing single-window route hashes before deriving a separate
executable. No original script, original receipt, product file or live user
profile is modified. The only additional input is a temporary TextEdit document.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import sys

BLOBS = {
    "ui.sh": "7a8adbee1945c84e71fd107229e2f246d614155b",
    "ime.sh": "cbf37e498ceccac9fd685eec7b0f1b3670ca6112",
    "ime-textedit.h": "a05b4647569244bbe3bb34ccca236543d236df1b",
    "native-quit.h": "f0892e1d3575bf72c8f1cebbdf3c65d7c7c4ec2a",
}
ROUTED = {
    "ui.sh": "3e61cce581e924b1c1a216721842a0c81de75e55",
    "ime.sh": "19a6e9df29dc572f3e06c8a4ffef5bd9a3775908",
}


def blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()


def exact_replace(source, old, new, count=1):
    if source.count(old) != count:
        raise RuntimeError("Unexpected immutable probe replacement count")
    return source.replace(old, new)


def routed_inputs(directory):
    originals = {}
    for name, expected in BLOBS.items():
        data = (directory / name).read_bytes()
        if blob(data) != expected:
            raise RuntimeError("Pinned probe blob mismatch: " + name)
        originals[name] = data
    ui = originals["ui.sh"].decode()
    ime = originals["ime.sh"].decode()
    for old, new in [
        ('press(@"main-nav-library"); press(@"settings-nav-tasksArchive")',
         'press(@"main-go-back"); press(@"settings-nav-tasksArchive")'),
        ('!cleanClick(@"main-nav-library")||', ''),
        ('    if (press(@"main-nav-modules")) {',
         '    press(@"main-go-back");\n    if (press(@"main-nav-modules")) {'),
        ('            cleanClick(@"main-nav-modules");',
         '            cleanClick(@"main-go-back");\n            cleanClick(@"main-nav-modules");'),
        ('    if (press(@"main-nav-library")) {',
         '    inventory();\n    if (elements[@"settings-nav-memoArchive"]) {'),
    ]:
        ui = exact_replace(ui, old, new)
    ime = exact_replace(ime, 'go(@"main-nav-library");go(@"settings-nav-memoArchive");',
                        'go(@"settings-nav-memoArchive");', 3)
    if any(blob(source.encode()) != ROUTED[name]
           for name, source in [("ui.sh", ui), ("ime.sh", ime)]):
        raise RuntimeError("Single-window route hash mismatch")
    return originals, ui, ime


# The original functions remain unchanged in the additional executable, except
# the call sequence and diagnostic disk/desktop-image calls of its reopen helper.
# Whole-document readback in a fresh PID remains the persistence assertion.
CROSS_APP = r'''
static BOOL crossOwns(id box,pid_t pid) {
    if(!box)return NO;pid_t actual=0;
    return AXUIElementGetPid((__bridge AXUIElementRef)box,&actual)==kAXErrorSuccess && actual==pid;
}
static BOOL crossSame(id a,id b,NSString *ident) {
    if(!a||!b)return NO;
    return CFEqual((__bridge CFTypeRef)a,(__bridge CFTypeRef)b) ||
       (ident.length && [scalar(attr((__bridge AXUIElementRef)a,@"AXIdentifier")) isEqual:ident]);
}
static BOOL crossFocused(AXUIElementRef owner,id target,NSRunningApplication *process,NSString *ident) {
    if(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=process.processIdentifier ||
       !crossOwns(target,process.processIdentifier))return NO;
    id focused=attr(owner,@"AXFocusedUIElement");
    return crossOwns(focused,process.processIdentifier) && crossSame(focused,target,ident);
}
// Find an actually exposed point of the exact known editor, including when
// its app is behind the source. No activation, AXPress or synthetic focus
// fallback is allowed during either direction of the tested gesture.
static BOOL crossClick(AXUIElementRef targetRoot,id target,NSRunningApplication *process,NSString *ident) {
    if(!crossOwns(target,process.processIdentifier))return NO;
    AXUIElementRef editor=(__bridge AXUIElementRef)target;
    id p=attr(editor,@"AXPosition"),s=attr(editor,@"AXSize");CGPoint o;CGSize z;
    if(!p||!s||CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID()||
      CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID()||
      !AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&o)||
      !AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&z)||z.width<24||z.height<20)return NO;
    CGRect screen=CGDisplayBounds(CGMainDisplayID());
    const double fractions[]={0.50,0.82,0.18,0.92,0.08,0.35,0.65};
    CGPoint point;BOOL found=NO;AXUIElementRef system=AXUIElementCreateSystemWide();
    for(int i=0;i<7&&!found;i++)for(int j=0;j<7&&!found;j++){
        CGPoint candidate=CGPointMake(o.x+z.width*fractions[i],o.y+z.height*fractions[j]);
        if(!CGRectContainsPoint(screen,candidate))continue;
        AXUIElementRef hit=NULL;
        if(AXUIElementCopyElementAtPosition(system,candidate.x,candidate.y,&hit)!=kAXErrorSuccess||!hit)continue;
        id node=CFBridgingRelease(hit);
        // Do not inspect arbitrary hit applications, only the expected PID.
        if(!crossOwns(node,process.processIdentifier))continue;
        for(int depth=0;node&&depth<12;depth++){
            if(crossSame(node,target,ident)){found=YES;point=candidate;break;}
            node=attr((__bridge AXUIElementRef)node,@"AXParent");
        }
    }
    CFRelease(system);
    if(!found){logEvent(@"crossAppBlocked",@{@"reason":@"verified editor has no exposed hit point",@"targetPID":@(process.processIdentifier)});return NO;}
    pid_t previous=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    CGEventType types[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
    for(int i=0;i<3;i++){
        CGEventRef e=CGEventCreateMouseEvent(NULL,types[i],point,kCGMouseButtonLeft);
        if(!e)return NO;if(i)CGEventSetIntegerValueField(e,kCGMouseEventClickState,1);
        CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(45);
    }
    waitMS(420);
    BOOL focused=crossFocused(targetRoot,target,process,ident);
    logEvent(@"crossAppPointer",@{@"fromPID":@(previous),@"targetPID":@(process.processIdentifier),
        @"actualFrontPID":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),
        @"target":ident.length?ident:@"synthetic-TextEdit-document",
        @"verifiedExactHit":@YES,@"focused":@(focused),@"point":@[@(point.x),@(point.y)]});
    return focused;
}
static NSString *crossText(id editor){
    id v=editor?attr((__bridge AXUIElementRef)editor,@"AXValue"):nil;
    return [v isKindOfClass:NSString.class]?v:nil;
}
static BOOL crossEnd(id editor,NSString *value){
    if(!editor||!value)return NO;
    AXUIElementRef e=(__bridge AXUIElementRef)editor;
    CFRange end=CFRangeMake((CFIndex)value.length,0);
    AXValueRef r=AXValueCreate(kAXValueCFRangeType,&end);
    if(!r)return NO;AXError result=AXUIElementSetAttributeValue(e,kAXSelectedTextRangeAttribute,r);CFRelease(r);
    waitMS(120);id actual=attr(e,@"AXSelectedTextRange");CFRange selected;
    return result==kAXErrorSuccess && actual && CFGetTypeID((__bridge CFTypeRef)actual)==AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)actual,kAXValueCFRangeType,&selected) &&
        selected.location==(CFIndex)value.length && selected.length==0;
}
static BOOL crossKeys(NSRunningApplication *owner,BOOL commit){
    NSRunningApplication *subject=app;
    app=owner;
    BOOL ok=front();
    if(ok&&![currentIME() isEqual:imeID(chosen)]){
        TISSelectInputSource(chosen);waitMS(350);
    }
    int codes[]={45,34,4,0,31};
    for(int i=0;ok&&i<5;i++)ok=keyDownUp(codes[i]);
    waitMS(420);
    if(ok&&commit){ok=keyDownUp(49);waitMS(450);}
    app=subject;
    return ok;
}
static BOOL crossHasHan(NSString *value){
    return value.length && [value rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithRange:NSMakeRange(0x4e00,0x5200)]].location!=NSNotFound;
}
static BOOL crossSettledSuffix(NSString *before,NSString *after,NSString **suffix){
    if(!before||!after||![after hasPrefix:before])return NO;
    NSString *delta=[after substringFromIndex:before.length];
    if(suffix)*suffix=delta;
    // The reference may commit raw Pinyin, select Han, or cancel; never
    // count the still-marked display ("ni hao") as settled.
    return !delta.length||[delta isEqual:@"nihao"]||
        (crossHasHan(delta)&&![delta containsString:@"ni hao"]&&![delta containsString:@"nihao"]);
}
static BOOL crossAppQualification(void){
    go(@"product-permission-guidance-close");go(@"settings-nav-memoArchive");inventory();
    NSRunningApplication *near=app;AXUIElementRef nearRoot=root;
    id nearEditor=elements[editorID];id nearWindow=nearEditor?attr((__bridge AXUIElementRef)nearEditor,@"AXWindow"):nil;
    if(!crossOwns(nearEditor,near.processIdentifier)||!crossOwns(nearWindow,near.processIdentifier)){
        logEvent(@"crossAppBlocked",@{@"reason":@"exact candidate editor/window unavailable"});return NO;
    }
    CGRect screen=CGDisplayBounds(CGMainDisplayID());
    if(screen.size.width<900||screen.size.height<600){
        logEvent(@"crossAppBlocked",@{@"reason":@"no safely exposed two-app desktop"});return NO;
    }
    referenceFrame(nearWindow,CGPointMake(CGRectGetMinX(screen)+14,CGRectGetMinY(screen)+44),
        CGSizeMake(MIN(820,MAX(740,screen.size.width*0.68)),MIN(640,screen.size.height-90)));
    NSString *name=[@"Nearpane-cross-app-" stringByAppendingString:[[NSUUID UUID] UUIDString]];
    NSString *file=[NSProcessInfo.processInfo.environment[@"RUNNER_TEMP"] stringByAppendingPathComponent:
        [name stringByAppendingString:@".txt"]];
    NSError *error=nil;
    if(![@"独立合成TextEdit对照。\n" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:&error]||
       run(@"/usr/bin/open",@[@"-a",@"TextEdit",file])!=0)return NO;
    waitMS(850);
    NSRunningApplication *te=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.TextEdit"].firstObject;
    if(!te)return NO;
    AXUIElementRef teRoot=AXUIElementCreateApplication(te.processIdentifier);AXUIElementSetMessagingTimeout(teRoot,1);
    // Locate only the unique fixture file opened above, not a generic front window.
    root=teRoot;id teWindow=textEditWindow(name);root=nearRoot;
    id teEditor=referenceText(teWindow,0);
    if(!crossOwns(teWindow,te.processIdentifier)||!crossOwns(teEditor,te.processIdentifier)){
        CFRelease(teRoot);return NO;
    }
    id doc=attr((__bridge AXUIElementRef)teWindow,@"AXDocument");
    if([doc isKindOfClass:NSString.class] && [doc length] &&
       ![[[[NSURL URLWithString:doc] path] stringByResolvingSymlinksInPath] isEqual:[file stringByResolvingSymlinksInPath]] &&
       ![[doc stringByResolvingSymlinksInPath] isEqual:[file stringByResolvingSymlinksInPath]]){
        logEvent(@"crossAppBlocked",@{@"reason":@"TextEdit document identity mismatch"});CFRelease(teRoot);return NO;
    }
    referenceFrame(teWindow,CGPointMake(CGRectGetMaxX(screen)-350,CGRectGetMinY(screen)+120),CGSizeMake(332,300));
    waitMS(450);
    inventory(); nearEditor=elements[editorID];
    BOOL result=NO;
    do {
        // Real native reference: in-progress Pinyin in TextEdit, click Nearpane
        // while still marked, then click the exact same TextEdit editor back.
        if(!crossClick(teRoot,teEditor,te,@""))break;
        NSString *refBefore=crossText(teEditor);
        if(!refBefore||![refBefore containsString:@"独立合成TextEdit对照。"]||!crossEnd(teEditor,refBefore)||
           !crossKeys(te,NO))break;
        NSString *refDuring=crossText(teEditor);
        if(!refDuring||![suffixFrom(refBefore,refDuring) isEqual:@"ni hao"])break;
        if(!crossClick(nearRoot,nearEditor,near,editorID))break;
        NSString *refBlur=crossText(teEditor);
        if(!crossClick(teRoot,teEditor,te,@""))break;
        NSString *refAfter=crossText(teEditor),*expected=nil;
        BOOL referenceSettled=refBlur&&[refBlur hasPrefix:refBefore]&&crossSettledSuffix(refBefore,refAfter,&expected);
        logEvent(@"crossAppReference",@{@"during":suffixFrom(refBefore,refDuring),
            @"blur":refBlur?suffixFrom(refBefore,refBlur):@"unavailable",
            @"after":refAfter?suffixFrom(refBefore,refAfter):@"unavailable",
            @"settled":@(referenceSettled)});
        if(!referenceSettled)break;

        // Candidate: same physical app pair, reverse direction, same Pinyin
        // letters, without an AX focus rescue or arbitrary document replacement.
        if(!crossClick(nearRoot,nearEditor,near,editorID))break;
        NSString *before=crossText(nearEditor);
        if(!before||!crossEnd(nearEditor,before)||!crossKeys(near,NO))break;
        NSString *during=crossText(nearEditor);
        if(!during||![suffixFrom(before,during) isEqual:@"ni hao"])break;
        if(!crossClick(teRoot,teEditor,te,@""))break;
        NSString *blur=crossText(nearEditor);
        if(!crossClick(nearRoot,nearEditor,near,editorID))break;
        NSString *after=crossText(nearEditor),*actual=nil;
        BOOL same=blur&&[blur hasPrefix:before]&&crossSettledSuffix(before,after,&actual)&&[actual isEqual:expected]&&
            [suffixFrom(before,blur) isEqual:suffixFrom(refBefore,refBlur)];
        BOOL refPreserved=[crossText(teEditor) isEqual:refAfter];
        logEvent(@"crossAppCandidate",@{@"during":suffixFrom(before,during),
            @"blur":blur?suffixFrom(before,blur):@"unavailable",
            @"after":after?suffixFrom(before,after):@"unavailable",
            @"matchesNativeReference":@(same),@"otherDocumentPreserved":@(refPreserved)});
        if(!same||!refPreserved||!crossEnd(nearEditor,after))break;

        // One real subsequent Pinyin+Space after the return must append Han to
        // the existing complete text rather than overwrite a prior match.
        if(!crossFocused(nearRoot,nearEditor,near,editorID)||!crossKeys(near,YES))break;
        NSString *next=crossText(nearEditor);
        BOOL appended=next&&[next hasPrefix:after]&&crossHasHan([next substringFromIndex:after.length]);
        logEvent(@"crossAppNextInput",@{@"focused":@(crossFocused(nearRoot,nearEditor,near,editorID)),
            @"appendedHan":@(appended),@"previousLength":@(after.length),@"resultLength":@(next.length),
            @"otherDocumentPreserved":@([crossText(teEditor) isEqual:refAfter])});
        if(!appended||![crossText(teEditor) isEqual:refAfter])break;
        ace++;result=YES;
    } while(0);
    CFRelease(teRoot);
    if(!result)logEvent(@"crossAppBlocked",@{@"reason":@"cross-app reference, candidate, or return input did not qualify"});
    return result;
}
'''


def derive(originals, ui, ime):
    core = ui.split("<<'OBJC'\n", 1)[1].split("\nOBJC\n", 1)[0]
    body = ime.split("cat > \"$temp/ime.m\" <<'OBJC'\n", 1)[1].split("\nOBJC\n", 1)[0]
    # Preserve normal product-menu exit and fresh process readback. This extra
    # run deliberately does not capture unrelated desktop windows or enumerate
    # whole profile directories: the completed original probe owns those receipts.
    body = exact_replace(body, '});diskIME(@"beforeQuit");', '});')
    body = exact_replace(body, ' diskIME(@"verifiedExit");run', ' run')
    body = exact_replace(body, ' diskIME(@"afterReopen");shot(@"08-fresh-candidate-notebook");', '')
    old = '''   trial(@"space",1);trial(@"escape",2);trial(@"switch",3);trial(@"switch",4);trial(@"space",5);
   trial(@"same-window-search",6);trial(@"same-window-search",7);textBeforeQuit=fullText();
   referenceTextEdit();'''
    body = exact_replace(body, old,
                         '   if(!crossAppQualification())skipped++;else textBeforeQuit=fullText();')
    body = exact_replace(body, 'int main(void){@autoreleasepool{',
                         CROSS_APP + '\nint main(void){@autoreleasepool{')
    return core, body


def summarize(events, status, source):
    rows = lambda kind: [r for r in events if r.get("kind") == kind]
    failures = []
    def check(ok, text):
        if not ok:
            failures.append(text)
    check(status == 0, f"additional probe exited {status}")
    check(not rows("crossAppBlocked"), "cross-app physical run blocked or failed")
    reference = rows("crossAppReference")
    candidate = rows("crossAppCandidate")
    next_input = rows("crossAppNextInput")
    check(len(reference)==1 and reference[0].get("during")=="ni hao" and reference[0].get("settled"),
          "no settled real TextEdit cross-app comparison")
    check(len(candidate)==1 and candidate[0].get("during")=="ni hao" and
          candidate[0].get("matchesNativeReference") and candidate[0].get("otherDocumentPreserved") and
          bool(reference) and candidate[0].get("after")==reference[0].get("after"),
          "candidate did not reproduce native cross-app settlement")
    check(len(next_input)==1 and next_input[0].get("focused") and next_input[0].get("appendedHan")
          and next_input[0].get("otherDocumentPreserved"), "first input after return not verified")
    pointers = [p for p in rows("crossAppPointer") if p.get("fromPID")!=p.get("targetPID")]
    expected_targets=["notebook-editor-document","synthetic-TextEdit-document",
                      "notebook-editor-document","synthetic-TextEdit-document","notebook-editor-document"]
    check(len(pointers)>=5 and [p.get("target") for p in pointers[-5:]]==expected_targets and
          all(p.get("verifiedExactHit") and p.get("focused") and
          p.get("actualFrontPID")==p.get("targetPID") for p in pointers),
          "physical cross-app gestures and target focus incomplete")
    check(any(r.get("positiveHanControls",0)>0 and r.get("skippedTrials")==0 and
              r.get("original")==r.get("actualRestored") for r in rows("finish")),
          "native positive control or input-source restoration missing")
    check(any(r.get("wholeTextEqualsBeforeQuit") and r.get("wholeTextEqualsLastTrial") and
              r.get("previousPID")!=r.get("newPID") and
              r.get("beforeLength")==r.get("afterLength") and r.get("afterLength",0)>0
              for r in rows("reopenedComposition")), "fresh-process whole original document not preserved")
    return dict(source=source, reference=reference, candidate=candidate,
                pointers=pointers, nextInput=next_input, reopens=rows("reopenedComposition"),
                failures=failures, passed=not failures)


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--pinned-audit", required=True, type=Path)
    parser.add_argument("--original-summary", required=True, type=Path)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args=parser.parse_args()
    env=dict(os.environ)
    if sys.platform!="darwin" or env.get("GITHUB_ACTIONS")!="true" or env.get("RUNNER_ENVIRONMENT")!="github-hosted":
        raise RuntimeError("Disposable GitHub-hosted macOS required")
    source=env.get("USAGE_SOURCE","")
    app=args.app.resolve(strict=True)
    runner=Path(env["RUNNER_TEMP"]).resolve(strict=True)
    if runner not in app.parents or not re.fullmatch("[a-f0-9]{40}",source):
        raise RuntimeError("Not the exact disposable development artifact")
    original=json.loads(args.original_summary.read_text())
    if original.get("source")!=source or original.get("passed") is not True:
        raise RuntimeError("The original immutable probe did not pass for this source")
    info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
    if (info["NearpaneSourceRevision"],info["CFBundleShortVersionString"],str(info["CFBundleVersion"])) != (
         source,env["USAGE_VERSION"],env["USAGE_BUILD"]) or env["USAGE_VERSION"] not in ("0.0.20","0.0.21"):
        raise RuntimeError("Candidate identity mismatch")
    subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)
    originals,ui,ime=routed_inputs(args.pinned_audit)
    core,body=derive(originals,ui,ime)
    out=args.output.resolve()
    out.mkdir(parents=True,exist_ok=False)
    env.update(APP=str(app),OUT=str(out))
    env.pop("NP_MENU_MINI",None);env.pop("NP_BELOW",None)
    with tempfile.TemporaryDirectory(prefix="nearpane-cross-app-",dir=runner) as td:
        temp=Path(td)
        (temp/"core.m").write_text(core)
        (temp/"ime.m").write_text(body)
        for name in ("ime-textedit.h","native-quit.h"):
            (temp/name).write_bytes(originals[name])
        subprocess.run(["xcrun","clang","-O1","-fobjc-arc","-framework","Carbon",
                        "-framework","AppKit","-framework","ApplicationServices",
                        str(temp/"ime.m"),"-o",str(temp/"ime")],check=True)
        subprocess.run(["open",str(app)],check=True)
        import time
        time.sleep(2)
        with (out/"cross-app.log").open("w") as log:
            status=subprocess.run([str(temp/"ime")],env=env,stdout=log,stderr=subprocess.STDOUT).returncode
    event_path=out/"ime-events.jsonl"
    events=[json.loads(line) for line in event_path.read_text().splitlines() if line] if event_path.exists() else []
    result=summarize(events,status,source)
    (out/"cross-app-summary.json").write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    print(json.dumps(result,ensure_ascii=False))
    return int(not result["passed"])


if __name__=="__main__":
    raise SystemExit(main())
