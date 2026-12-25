#!/usr/bin/env python3
"""Exact-context native Pinyin comparison on one disposable macOS 27 job.

This is separate diagnostic evidence, not a replacement for the immutable
4a06799f probe's FAIL or the 0de5e975 cross-app qualification. No production
source or live data: each trial starts with the same exact synthetic prefix,
and nothing except the new fixture receives actual keyboard input.
"""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

SOURCE = "142f26c34b9103dcdd64211ac4537130eb245a0e"
EXE = "3dc1f0cff6a88f7a99269895417676e8bb05ab658bfeaa6e1b43ff6514bf245b"
ORIGIN_DIGEST = "6d16d2c8d098f7d238e9496d9c5194f473a33d4c8d28480f18761e629f2bc752"
FAIL_DIGEST = "25d5983c7e2e90403ce8203a3736d48b6d9ee17f0fe26682f1b552e6356ca053"
BASE_SCRIPT_BLOB = "1a5362e1e5abf0da6777735f7cbf6769b5bd1792"
PREFIX = "独立合成对照。"
ROUTES = ("space", "escape", "same-window-search", "cross-app")
EQUIVALENT = r'''
static NSString * const eqPrefix = @"独立合成对照。";
static BOOL eqCaret(id editor,NSString *value){
    id r=attr((__bridge AXUIElementRef)editor,@"AXSelectedTextRange");CFRange actual;
    return r&&CFGetTypeID((__bridge CFTypeRef)r)==AXValueGetTypeID()&&
        AXValueGetValue((__bridge AXValueRef)r,kAXValueCFRangeType,&actual)&&
        actual.location==(CFIndex)value.length&&actual.length==0;
}
static BOOL eqKey(AXUIElementRef owner,id editor,NSRunningApplication *process,NSString *ident,int code){
    if(!crossFocused(owner,editor,process,ident))return NO;
    NSRunningApplication *subject=app;app=process;BOOL ok=keyDownUp(code);app=subject;return ok;
}
static BOOL eqLetters(AXUIElementRef owner,id editor,NSRunningApplication *process,NSString *ident){
    int codes[]={45,34,4,0,31};
    for(int i=0;i<5;i++)if(!eqKey(owner,editor,process,ident,codes[i]))return NO;
    waitMS(440);return crossFocused(owner,editor,process,ident);
}
static BOOL eqSeedNear(AXUIElementRef owner,id editor,NSRunningApplication *process,NSString *expectedPrior){
    if(!crossClick(owner,editor,process,editorID))return NO;
    NSString *old=crossText(editor);
    // Only a fresh, empty, disposable notebook or a preceding known synthetic trial.
    if(!old||![old isEqual:expectedPrior])return NO;
    if(old.length){
        if(!eqKey(owner,editor,process,editorID,53))return NO;waitMS(200);
        if(!crossClick(owner,editor,process,editorID))return NO;
        old=crossText(editor);
        // Never clear a different document or unexpected text.
        if(!old||![old isEqual:expectedPrior])return NO;
    }
    AXUIElementRef e=(__bridge AXUIElementRef)editor;
    CFRange range=CFRangeMake(0,(CFIndex)old.length);
    AXValueRef r=AXValueCreate(kAXValueCFRangeType,&range);if(!r)return NO;
    AXError selected=AXUIElementSetAttributeValue(e,kAXSelectedTextRangeAttribute,r);CFRelease(r);
    id actual=attr(e,@"AXSelectedTextRange");CFRange read;
    if(selected!=kAXErrorSuccess||!actual||CFGetTypeID((__bridge CFTypeRef)actual)!=AXValueGetTypeID()||
       !AXValueGetValue((__bridge AXValueRef)actual,kAXValueCFRangeType,&read)||
       read.location!=0||read.length!=(CFIndex)old.length)return NO;
    if(AXUIElementSetAttributeValue(e,kAXSelectedTextAttribute,(__bridge CFStringRef)eqPrefix)!=kAXErrorSuccess)return NO;
    waitMS(300);
    return [crossText(editor) isEqual:eqPrefix]&&crossEnd(editor,eqPrefix)&&crossFocused(owner,editor,process,editorID);
}
static id eqFindTextEdit(AXUIElementRef owner,id editor,NSRunningApplication *process){
    if(!crossFocused(owner,editor,process,@""))return nil;
    CGEventRef down=CGEventCreateKeyboardEvent(NULL,3,true),up=CGEventCreateKeyboardEvent(NULL,3,false);
    if(!down||!up){if(down)CFRelease(down);if(up)CFRelease(up);return nil;}
    CGEventSetFlags(down,kCGEventFlagMaskCommand);CGEventSetFlags(up,kCGEventFlagMaskCommand);
    CGEventPost(kCGHIDEventTap,down);waitMS(60);CGEventPost(kCGHIDEventTap,up);
    CFRelease(down);CFRelease(up);waitMS(450);
    id field=attr(owner,@"AXFocusedUIElement");
    NSString *role=field?scalar(attr((__bridge AXUIElementRef)field,@"AXRole")):@"";
    id fieldWindow=field?attr((__bridge AXUIElementRef)field,@"AXWindow"):nil;
    id editorWindow=attr((__bridge AXUIElementRef)editor,@"AXWindow");
    if(!crossOwns(field,process.processIdentifier)||!crossSame(fieldWindow,editorWindow,@"")||
       !([role isEqual:@"AXTextField"]||[role isEqual:@"AXComboBox"]))return nil;
    return crossClick(owner,editor,process,@"")?field:nil;
}
static NSDictionary *eqTrial(NSString *route,NSString *side,AXUIElementRef owner,id editor,
         NSRunningApplication *process,NSString *ident,AXUIElementRef peerRoot,id peer,
         NSRunningApplication *peerProcess,NSString *peerID,id search){
    if(!crossClick(owner,editor,process,ident)||![crossText(editor)isEqual:eqPrefix]||!crossEnd(editor,eqPrefix))return nil;
    NSString *before=crossText(editor),*peerBefore=crossText(peer);
    if(![currentIME()isEqual:imeID(chosen)]){TISSelectInputSource(chosen);waitMS(350);}
    if(![before isEqual:eqPrefix]||!peerBefore||!eqCaret(editor,before)||
       ![currentIME() isEqual:imeID(chosen)]||!eqLetters(owner,editor,process,ident))return nil;
    NSString *during=crossText(editor);
    logEvent(@"equivalentComposition",@{@"route":route,@"side":side,@"before":before,
       @"during":during?:@"unavailable",@"pid":@(process.processIdentifier),@"source":currentIME()});
    if(![during isEqual:[before stringByAppendingString:@"ni hao"]])return nil;
    NSString *blur=nil,*returned=nil;
    int finalCode=49;
    if([route isEqual:@"escape"])finalCode=53;
    if([route isEqual:@"same-window-search"]){
        if(ident.length){
            inventory();NSString *entry=elements[@"notebook-search"]?@"notebook-search":@"notebook-resume-search";
            if(!physical(entry))return nil;inventory();search=elements[@"notebook-search"];
            if(!crossFocused(owner,search,process,@"notebook-search")||!elements[editorID])return nil;
        }else if(!crossClick(owner,search,process,@""))return nil;
        blur=crossText(editor);
        if(!crossClick(owner,editor,process,ident))return nil;
        returned=crossText(editor);
    }else if([route isEqual:@"cross-app"]){
        if(!crossClick(peerRoot,peer,peerProcess,peerID))return nil;
        blur=crossText(editor);
        if(!crossClick(owner,editor,process,ident))return nil;
        returned=crossText(editor);
    }
    if([route isEqual:@"same-window-search"]||[route isEqual:@"cross-app"]){
        // Do not position or force unmark after returning. A displaced caret or
        // unverified focus cannot be compared to a naturally restored editor.
        if(!blur||!returned||![blur hasPrefix:before]||![returned hasPrefix:before]||
           !eqCaret(editor,returned)){
            logEvent(@"equivalentReturnUnqualified",@{@"route":route,@"side":side,
                @"blur":blur?:@"unavailable",@"returned":returned?:@"unavailable",
                @"endCaret":@(returned&&eqCaret(editor,returned))});
            return nil;
        }
    }
    if(!eqKey(owner,editor,process,ident,finalCode))return nil;waitMS(450);
    NSString *final=crossText(editor);
    BOOL preserved=final&&[final hasPrefix:before]&&[crossText(peer) isEqual:peerBefore];
    if(!preserved){logEvent(@"equivalentInvalidState",@{@"route":route,@"side":side,
        @"before":before,@"during":during,@"final":final?:@"unavailable",@"peerBefore":peerBefore,
        @"peerAfter":crossText(peer)?:@"unavailable"});return nil;}
    return @{@"route":route,@"side":side,@"before":before,@"during":during,
        @"blur":(id)blur?:[NSNull null],@"returned":(id)returned?:[NSNull null],@"final":final,
        @"peerUnchanged":@YES,@"finalKey":finalCode==49?@"space":@"escape",
        @"endCaretBeforeLetters":@YES,@"physicalFocusVerified":@YES,@"source":currentIME()};
}
static BOOL eqInMain(id element,id main,NSRunningApplication *near){
    if(!crossOwns(main,near.processIdentifier)||!crossOwns(element,near.processIdentifier))return NO;
    id window=attr((__bridge AXUIElementRef)element,@"AXWindow");
    return crossOwns(window,near.processIdentifier)&&crossSame(window,main,@"");
}
static void eqNotebookState(NSString *stage,NSRunningApplication *near){
    id main=elements[@"nearpane-main-window"],editor=elements[editorID],back=elements[@"main-go-back"];
    BOOL ownedEditor=eqInMain(editor,main,near);
    NSString *value=ownedEditor?crossText(editor):nil;
    logEvent(@"equivalentNotebookPreflight",@{@"stage":stage,@"candidatePID":@(near.processIdentifier),
      @"ownsMainWindow":@(crossOwns(main,near.processIdentifier)),@"ownsBackInMain":@(eqInMain(back,main,near)),
      @"ownsEditorInMain":@(ownedEditor),@"front":@(front()),@"textIsString":@(value!=nil),
      @"textLength":value?@(value.length):@(-1),@"emptyText":@(value!=nil&&value.length==0)});
}
static BOOL eqOpenNotebook(NSRunningApplication *near){
    // The genuine first-open window is the permission/settings route. Only
    // its witnessed original Back control may return to the empty notebook.
    BOOL editorReady=NO,backReady=NO;
    for(int i=0;i<12;i++){
        inventory();id main=elements[@"nearpane-main-window"];
        editorReady=eqInMain(elements[editorID],main,near);
        backReady=eqInMain(elements[@"main-go-back"],main,near);
        if(front()&&(editorReady||backReady))break;
        waitMS(250);
    }
    eqNotebookState(@"before",near);
    if(!front()){inventory();eqNotebookState(@"after",near);return NO;}
    if(!editorReady){
        BOOL clicked=backReady&&physical(@"main-go-back"); // at most one verified native click
        logEvent(@"equivalentInitialBack",@{@"eligible":@(backReady),@"physicalClick":@(clicked)});
        if(!clicked){inventory();eqNotebookState(@"after",near);return NO;}
        for(int i=0;i<12;i++){
            inventory();
            if(front()&&eqInMain(elements[editorID],elements[@"nearpane-main-window"],near))break;
            waitMS(250);
        }
    }
    inventory();eqNotebookState(@"after",near);
    return front()&&eqInMain(elements[editorID],elements[@"nearpane-main-window"],near);
}
static BOOL crossAppQualification(void){
    NSRunningApplication *near=app;AXUIElementRef nearRoot=root;
    if(!eqOpenNotebook(near)){logEvent(@"equivalentBlocked",@{@"reason":@"verified initial notebook navigation unavailable"});return NO;}
    id nearEditor=elements[editorID],nearWindow=nearEditor?attr((__bridge AXUIElementRef)nearEditor,@"AXWindow"):nil;
    if(!crossOwns(nearEditor,near.processIdentifier)||!crossOwns(nearWindow,near.processIdentifier)||
       ![crossText(nearEditor)isEqual:@""]){
        logEvent(@"equivalentBlocked",@{@"reason":@"not a fresh empty isolated notebook"});return NO;
    }
    CGRect screen=CGDisplayBounds(CGMainDisplayID());
    if(screen.size.width<900||screen.size.height<600)return NO;
    referenceFrame(nearWindow,CGPointMake(CGRectGetMinX(screen)+14,CGRectGetMinY(screen)+44),
        CGSizeMake(MIN(820,MAX(740,screen.size.width*0.68)),MIN(640,screen.size.height-90)));
    NSArray *routes=@[@"space",@"escape",@"same-window-search",@"cross-app"];
    NSString *prior=@"";
    for(NSString *route in routes){@autoreleasepool{
        inventory();nearEditor=elements[editorID];
        // Return the previously tested native composition to a known clean
        // fixture using Escape and replace only the disposable synthetic text.
        if(!eqSeedNear(nearRoot,nearEditor,near,prior)){logEvent(@"equivalentBlocked",@{@"route":route,@"reason":@"fresh synthetic prefix setup failed"});return NO;}
        NSString *name=[@"Nearpane-equivalent-" stringByAppendingString:[[NSUUID UUID] UUIDString]];
        NSString *file=[NSProcessInfo.processInfo.environment[@"RUNNER_TEMP"] stringByAppendingPathComponent:
            [name stringByAppendingString:@".txt"]];
        if(![eqPrefix writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil]||
           run(@"/usr/bin/open",@[@"-a",@"TextEdit",file])!=0)return NO;
        waitMS(650);
        NSRunningApplication *te=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.TextEdit"].firstObject;
        if(!te)return NO;
        AXUIElementRef teRoot=AXUIElementCreateApplication(te.processIdentifier);AXUIElementSetMessagingTimeout(teRoot,1);
        root=teRoot;id window=textEditWindow(name);root=nearRoot;
        id teEditor=referenceText(window,0),teSearch=nil;
        BOOL ready=crossOwns(window,te.processIdentifier)&&crossOwns(teEditor,te.processIdentifier);
        id doc=ready?attr((__bridge AXUIElementRef)window,@"AXDocument"):nil;
        NSString *docPath=[doc isKindOfClass:NSString.class]?[[NSURL URLWithString:doc] path]:nil;
        ready=ready&&[doc isKindOfClass:NSString.class]&&
            ([[docPath stringByResolvingSymlinksInPath] isEqual:[file stringByResolvingSymlinksInPath]]||
             [[doc stringByResolvingSymlinksInPath] isEqual:[file stringByResolvingSymlinksInPath]]);
        if(ready){
            referenceFrame(window,CGPointMake(CGRectGetMaxX(screen)-350,CGRectGetMinY(screen)+120),CGSizeMake(332,300));
            waitMS(420);
            ready=crossClick(teRoot,teEditor,te,@"")&&[crossText(teEditor)isEqual:eqPrefix];
        }
        if(ready&&[route isEqual:@"same-window-search"]){
            // Open Find before letters are typed, never as the tested blur.
            teSearch=eqFindTextEdit(teRoot,teEditor,te);
            ready=teSearch!=nil;
        }
        NSDictionary *ref=ready?eqTrial(route,@"TextEdit",teRoot,teEditor,te,@"",nearRoot,nearEditor,near,editorID,teSearch):nil;
        if(ref)logEvent(@"equivalentTrial",ref);
        if(!ref){CFRelease(teRoot);logEvent(@"equivalentBlocked",@{@"route":route,@"side":@"TextEdit"});return NO;}
        ready=crossClick(nearRoot,nearEditor,near,editorID)&&[crossText(nearEditor)isEqual:eqPrefix];
        if(ready&&[route isEqual:@"same-window-search"]){
            inventory();if(!elements[@"notebook-search"]&&!elements[@"notebook-resume-search"])go(@"notebook-show-search");
            inventory();nearEditor=elements[editorID];
            ready=crossClick(nearRoot,nearEditor,near,editorID)&&[crossText(nearEditor)isEqual:eqPrefix];
        }
        NSDictionary *candidate=ready?eqTrial(route,@"Nearpane",nearRoot,nearEditor,near,editorID,teRoot,teEditor,te,@"",nil):nil;
        CFRelease(teRoot);
        if(candidate)logEvent(@"equivalentTrial",candidate);
        if(!candidate){logEvent(@"equivalentBlocked",@{@"route":route,@"side":@"Nearpane"});return NO;}
        prior=candidate[@"final"];
        if([route isEqual:@"space"]&&[ref[@"final"]isEqual:[eqPrefix stringByAppendingString:@"你好"]]&&
            [candidate[@"final"]isEqual:ref[@"final"]])ace++;
        if([route isEqual:@"escape"]&&(![ref[@"final"]isEqual:eqPrefix]||![candidate[@"final"]isEqual:eqPrefix]))return NO;
    }}
    return YES;
}
'''


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read_exact(path, digest):
    data = path.read_bytes()
    if sha(data) != digest:
        raise RuntimeError("Original FAIL evidence identity mismatch: " + path.name)
    return json.loads(data)


def load_pinned_base(path):
    data = path.read_bytes()
    if hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest() != BASE_SCRIPT_BLOB:
        raise RuntimeError("Immutable 0de5e975 cross-app probe blob mismatch")
    spec = importlib.util.spec_from_file_location("pinned_cross_app", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def settlement(row):
    returned = row.get("returned")
    final = row.get("final")
    # The AX display after return alone cannot tell whether a marked string
    # was committed. Observe a real subsequent Space in the same focused editor.
    if returned == PREFIX + "ni hao" and final == PREFIX + "你好":
        return "retained_marked_then_Han_commit"
    if returned in (PREFIX, PREFIX+"nihao", PREFIX+"ni hao", PREFIX+"你好") and final == returned+" ":
        return "cancelled_on_return" if returned == PREFIX else "already_committed_on_return"
    return "NOT_QUALIFIED"


def summarize(events, status):
    rows = lambda kind: [r for r in events if r.get("kind") == kind]
    comparisons = {}
    for route in ROUTES:
        ref = [r for r in rows("equivalentTrial") if r.get("route")==route and r.get("side")=="TextEdit"]
        candidate = [r for r in rows("equivalentTrial") if r.get("route")==route and r.get("side")=="Nearpane"]
        result = {"reference": ref, "candidate": candidate, "status": "NOT_QUALIFIED"}
        comparisons[route] = result
        if len(ref)!=1 or len(candidate)!=1:
            continue
        a,b=ref[0],candidate[0]
        if not all(r.get("before")==PREFIX and r.get("during")==PREFIX+"ni hao" and
                   r.get("peerUnchanged") and r.get("physicalFocusVerified") and r.get("endCaretBeforeLetters")
                   and r.get("source")=="com.apple.inputmethod.SCIM.ITABC" for r in (a,b)):
            continue
        if route in ("space","escape"):
            expected = PREFIX+"你好" if route=="space" else PREFIX
            if a["final"]==expected:
                result["status"]="PASS" if b["final"]==expected else "MISMATCH"
        else:
            result["nativeSettlement"] = settlement(a)
            result["candidateSettlement"] = settlement(b)
            if result["nativeSettlement"]!="NOT_QUALIFIED":
                same = all(a[k]==b[k] for k in ("blur","returned","final"))
                result["status"]="PASS" if same and result["candidateSettlement"]==result["nativeSettlement"] else "MISMATCH"
    controls = all(comparisons[r]["status"]=="PASS" for r in ("space","escape"))
    restored = any(r.get("positiveHanControls",0)>0 and r.get("skippedTrials")==0 and
                   r.get("original")==r.get("actualRestored") for r in rows("finish"))
    reopen = any(r.get("wholeTextEqualsBeforeQuit") and r.get("wholeTextEqualsLastTrial") and
                 r.get("previousPID")!=r.get("newPID") and r.get("beforeLength")==r.get("afterLength")>0
                 for r in rows("reopenedComposition"))
    qualified = status==0 and controls and restored and reopen and not rows("equivalentBlocked") and \
        all(v["status"]=="PASS" for v in comparisons.values())
    return dict(source=SOURCE, originalQualification="FAIL_UNCHANGED",
        originalRun=51851621096, originalArtifact=17874736081,
        comparisons=comparisons, controlsPassed=controls, sourceRestored=restored,
        wholeDocumentReopened=reopen, blocked=rows("equivalentBlocked"),
        invalidState=rows("equivalentInvalidState"), unqualifiedReturn=rows("equivalentReturnUnqualified"),
        executableStatus=status, passed=qualified)


def main():
    p=argparse.ArgumentParser()
    p.add_argument("--pinned-audit",type=Path,required=True)
    p.add_argument("--pinned-cross-app",type=Path,required=True)
    p.add_argument("--failed-receipt-dir",type=Path,required=True)
    p.add_argument("--app",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    args=p.parse_args()
    env=dict(os.environ)
    if sys.platform!="darwin" or env.get("GITHUB_ACTIONS")!="true" or env.get("RUNNER_ENVIRONMENT")!="github-hosted":
        raise RuntimeError("Disposable GitHub-hosted macOS required")
    if not subprocess.check_output(["sw_vers","-productVersion"],text=True).startswith("27."):
        raise RuntimeError("The diagnostic must use the same macOS 27 generation")
    runner=Path(env["RUNNER_TEMP"]).resolve(strict=True)
    app=args.app.resolve(strict=True)
    if runner not in app.parents or runner not in args.failed_receipt_dir.resolve().parents:
        raise RuntimeError("Expected isolated artifact and original FAIL receipts under RUNNER_TEMP")
    origin=read_exact(args.failed_receipt_dir/"origin.json",ORIGIN_DIGEST)
    old=read_exact(args.failed_receipt_dir/"ime-summary.json",FAIL_DIGEST)
    if (origin.get("run"),origin.get("source"),origin.get("digest"),old.get("source"),old.get("passed")) != (
       51847882255,SOURCE,"sha256:3f9676f61423d7cac918e51a058f6149f1569dcaad147ede484820bf82be5d37",SOURCE,False):
        raise RuntimeError("Wrong prior qualification")
    info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
    if (info["NearpaneSourceRevision"],info["CFBundleShortVersionString"],str(info["CFBundleVersion"]),
        info["CFBundleIdentifier"],sha((app/"Contents/MacOS/NearpaneHost").read_bytes())) != (
        SOURCE,"0.0.20","141","com.holdsnow.nearpane.alpha",EXE):
        raise RuntimeError("Wrong exact audited candidate")
    subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)
    base=load_pinned_base(args.pinned_cross_app)
    originals,ui,ime=base.routed_inputs(args.pinned_audit)
    core,body=base.derive(originals,ui,ime)
    helpers=base.CROSS_APP.split("static BOOL crossSettledSuffix",1)[0]
    body=base.exact_replace(body,base.CROSS_APP,helpers+EQUIVALENT)
    # The pinned IME stage assumes the original startup/setup has already
    # prepared modules and entered the notebook. This independent stage must
    # not run that setup or manufacture data before its strict empty guard.
    inherited_init = ''' run(@"/usr/bin/open",@[path]);waitMS(1000);go(@"product-permission-guidance-close");go(@"main-nav-modules");
 NSString *tasksID=@"module-enabled-com.holdsnow.nearpane.tasks";inventory();AXUIElementRef sw=(__bridge AXUIElementRef)elements[tasksID];
 if(sw&&[scalar(attr(sw,@"AXValue")) isEqual:@"0"])go(tasksID);
 go(@"settings-nav-memoArchive");'''
    body=base.exact_replace(body,inherited_init,' run(@"/usr/bin/open",@[path]);waitMS(1000);')
    output=args.output.resolve()
    output.mkdir(parents=True,exist_ok=False)
    env.update(APP=str(app),OUT=str(output),USAGE_SOURCE=SOURCE,USAGE_VERSION="0.0.20",USAGE_BUILD="141")
    env.pop("NP_MENU_MINI",None);env.pop("NP_BELOW",None)
    with tempfile.TemporaryDirectory(prefix="nearpane-equivalent-pinyin-",dir=runner) as td:
        temp=Path(td);(temp/"core.m").write_text(core);(temp/"ime.m").write_text(body)
        for name in ("ime-textedit.h","native-quit.h"):
            (temp/name).write_bytes(originals[name])
        subprocess.run(["xcrun","clang","-O1","-fobjc-arc","-framework","Carbon","-framework",
                        "AppKit","-framework","ApplicationServices",str(temp/"ime.m"),"-o",str(temp/"ime")],check=True)
        subprocess.run(["open",str(app)],check=True);time.sleep(2)
        with (output/"equivalent.log").open("w") as log:
            status=subprocess.run([str(temp/"ime")],env=env,stdout=log,stderr=subprocess.STDOUT).returncode
    event_path=output/"ime-events.jsonl"
    events=[json.loads(line) for line in event_path.read_text().splitlines()] if event_path.exists() else []
    result=summarize(events,status)
    (output/"equivalent-summary.json").write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    print(json.dumps(result,ensure_ascii=False))
    return int(not result["passed"])


if __name__=="__main__":
    raise SystemExit(main())
