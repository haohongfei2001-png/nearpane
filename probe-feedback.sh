#!/bin/bash
# 133, fresh hosted GUI only. No calls to the feedback transport.
set -euo pipefail
[[ "$(uname -s)" == Darwin && "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]] || exit 77
[[ "$OUT" == /* && -d "$OUT" && ! -e "$OUT/feedback-events.jsonl" ]] || exit 78
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$tmp" <<'PY'
import os, plistlib, re, subprocess, sys
from pathlib import Path
tmp = Path(sys.argv[1])
env = os.environ
info = plistlib.loads((Path(env["APP"])/"Contents/Info.plist").read_bytes())
identity = info["NearpaneSourceRevision"], info["CFBundleShortVersionString"], str(info["CFBundleVersion"])
if (identity != (env["USAGE_SOURCE"], env["USAGE_VERSION"], env["USAGE_BUILD"])
        or identity[1:] != ("0.0.13", "133") or not re.fullmatch("[a-f0-9]{40}", identity[0])):
    raise SystemExit("Wrong candidate")
# Reuse only the native helpers from audit 4460051b. Never run its older
# feedback scenario or its fixed-size typeMarker buffer with a long string.
def frozen(path, sha):
    if subprocess.check_output(["git","hash-object",path], text=True).strip() != sha:
        raise SystemExit("Unexpected fixture " + path)
    return Path(path).read_text()
ui = frozen("audit/ui.sh", "7a8adbee1945c84e71fd107229e2f246d614155b")
fb = frozen("audit/feedback.sh", "d9907f47367bfd255605a5b761041295f36d4746")
header = frozen("audit/native-quit.h", "f0892e1d3575bf72c8f1cebbdf3c65d7c7c4ec2a")
(tmp/"core.m").write_text(ui.split("<<'OBJC'\n",1)[1].split("\nOBJC\n",1)[0])
(tmp/"native-quit.h").write_text(header)
(tmp/"review.m").write_text(fb.split("<<'OBJC'\n",1)[1].split("static NSString *draft(",1)[0])
PY
cat >> "$tmp/review.m" <<'OBJC'
static NSString *previewID=@"np.feedback.preview", *confirmID=@"np.feedback.send";
static CGRect clipOf(id box) {
    CGRect clip=CGRectIntersection(CGDisplayBounds(CGMainDisplayID()),feedbackRect(ancestorRole(box,@"AXWindow")));
    id scroll=ancestorRole(box,@"AXScrollArea");
    return scroll ? CGRectIntersection(clip,feedbackRect(scroll)) : clip;
}
static NSString *readText(id box) {
    if (!box) return nil;
    id v=attr((__bridge AXUIElementRef)box,@"AXValue");
    return [v isKindOfClass:NSString.class] ? v : nil;
}
static BOOL headerClick(NSString *tag,CGFloat offset,BOOL expand) {
    if (hasControl(confirmID)) return NO;
    id row=elements[@"np.feedback.open"]; if(!row)return NO;
    scrollToHeader(row); CGRect rect=feedbackRect(row);
    if (CGRectIsEmpty(rect)||rect.size.width<100) return NO;
    CGFloat x=offset>0 ? CGRectGetMinX(rect)+offset : CGRectGetMaxX(rect)+offset;
    BOOL clicked=tryHeaderPoint(row,CGPointMake(x,CGRectGetMidY(rect)),tag);
    BOOL opened=isEditorOpen(), trigger=hasControl(previewID);
    snap(tag,YES);
    logEvent(@"row",@{@"part":tag,@"clicked":@(clicked),@"row":NSStringFromRect(rect),
                      @"editor":@(opened),@"previewButton":@(trigger)});
    return clicked && opened==expand && trigger==expand;
}
// The grouped form can expose only the nested draft's scroll bar. Scroll
// over the disclosure, never the text editor. No wheel events after Preview.
static BOOL revealTrigger(NSString *tag,CGRect *start,CGRect *visible) {
    for(int pass=0;pass<5;pass++) {
        inventory();
        id target=elements[previewID], row=elements[@"np.feedback.open"];
        if(!target||!row||elements[confirmID]||elements[@"np.feedback.edit"])return NO;
        *start=feedbackRect(target);*visible=clipOf(target);
        BOOL shown=!CGRectIsEmpty(*start)&&CGRectContainsRect(*visible,*start);
        logEvent(@"preview-visibility",@{@"case":tag,@"pass":@(pass),@"button":NSStringFromRect(*start),
            @"visible":NSStringFromRect(*visible),@"contained":@(shown)});
        if(shown)return YES;
        if(pass==4)break;
        CGRect header=feedbackRect(row);
        CGPoint p=CGPointMake(CGRectGetMidX(header),CGRectGetMidY(header));
        if(CGRectIsEmpty(header)||!CGRectContainsPoint(clipOf(row),p))break;
        AXUIElementRef system=AXUIElementCreateSystemWide(), raw=NULL;
        AXUIElementCopyElementAtPosition(system,p.x,p.y,&raw);CFRelease(system);
        if(!raw)break;
        id box=CFBridgingRelease(raw);AXUIElementRef hit=(__bridge AXUIElementRef)box;
        pid_t pid=0;AXUIElementGetPid(hit,&pid);
        if(pid!=app.processIdentifier||![attr(hit,@"AXIdentifier") isEqual:@"np.feedback.open"])break;
        int direction=(CGRectIsEmpty(*start)||CGRectGetMidY(*start)>CGRectGetMidY(*visible))?-1:1;
        int lines=(pass<2?direction:-direction)*12;
        CGEventRef cursor=CGEventCreateMouseEvent(NULL,kCGEventMouseMoved,p,kCGMouseButtonLeft);
        if(!cursor)break;
        CGEventPost(kCGHIDEventTap,cursor);CFRelease(cursor);waitMS(80);
        CGEventRef wheel=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitLine,1,lines);
        if(!wheel)break;
        CGEventSetLocation(wheel,p);CGEventPost(kCGHIDEventTap,wheel);CFRelease(wheel);
        logEvent(@"form-wheel",@{@"case":tag,@"owner":@(pid),@"point":@[@(p.x),@(p.y)],@"lines":@(lines)});
        waitMS(440);
    }
    snap([tag stringByAppendingString:@"-blocked-scroll"],YES);
    return NO;
}
static unsigned unacknowledged=0;
static BOOL observeReturn(NSString *tag,NSString *body,int sample) {
    id input=feedbackEditor(), owner=attr(root,@"AXFocusedUIElement");
    NSString *ownerID=owner?scalar(attr((__bridge AXUIElementRef)owner,@"AXIdentifier")):@"";
    NSString *draft=readText(input);
    BOOL gone=elements[previewID]&&!elements[confirmID]&&!elements[@"np.feedback.edit"]&&
              !elements[@"np.feedback.preview-text"]&&!elements[@"np.feedback.raw"];
    BOOL visible=input&&CGRectIntersectsRect(feedbackRect(input),clipOf(input));
    BOOL front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==app.processIdentifier;
    BOOL focused=input&&[attr((__bridge AXUIElementRef)input,@"AXFocused") boolValue];
    BOOL ownerMatches=input&&owner&&CFEqual((__bridge CFTypeRef)input,(__bridge CFTypeRef)owner);
    BOOL preserved=[draft isEqual:body];
    BOOL verified=gone&&visible&&front&&preserved&&focused&&ownerMatches;
    logEvent(@"return-sample",@{@"case":tag,@"sample":@(sample),@"previewGone":@(gone),
        @"visible":@(visible),@"front":@(front),@"draftPreserved":@(preserved),@"length":@(draft.length),
        @"focused":@(focused),@"owner":ownerID,@"ownerMatches":@(ownerMatches),@"verified":@(verified)});
    return verified;
}
static BOOL checkPreview(NSString *tag,NSString *prior,NSString *body) {
    if (hasControl(confirmID)||elements[@"np.feedback.edit"]||elements[@"np.feedback.preview-text"])return NO;
    id box=feedbackEditor(); if(!box||![readText(box) isEqual:prior])return NO;
    AXUIElementRef e=(__bridge AXUIElementRef)box;
    if(!prior.length) {
        AXUIElementPerformAction(e,CFSTR("AXScrollToVisible"));waitMS(150);
        if(!physicalMenuAction(e,@"反馈内容",@"np.feedback.text"))return NO;
        waitMS(180);
    }
    if(![attr(e,@"AXFocused") boolValue])return NO;
    CFRange range=CFRangeMake(0,prior.length);
    AXValueRef selection=AXValueCreate(kAXValueCFRangeType,&range);
    AXError rc=AXUIElementSetAttributeValue(e,kAXSelectedTextRangeAttribute,selection);
    CFRelease(selection);
    if (rc==kAXErrorSuccess)rc=AXUIElementSetAttributeValue(e,kAXSelectedTextAttribute,(__bridge CFStringRef)body);
    if(rc!=kAXErrorSuccess&&[readText(box) isEqual:prior]){
        logEvent(@"selection-unavailable",@{@"error":@(rc)});
        rc=AXUIElementSetAttributeValue(e,kAXValueAttribute,(__bridge CFStringRef)body);
    }
    waitMS(400);
    BOOL matches=[readText(feedbackEditor()) isEqual:body];
    logEvent(@"fixture",@{@"length":@(body.length),@"writeStatus":@(rc),@"matches":@(matches)});
    if(!matches||hasControl(confirmID))return NO;
    id trigger=elements[previewID];if(!trigger)return NO;
    id scroll=ancestorRole(trigger,@"AXScrollArea");
    id bar=scroll?attr((__bridge AXUIElementRef)scroll,@"AXVerticalScrollBar"):nil;
    if(bar){AXUIElementSetAttributeValue((__bridge AXUIElementRef)bar,kAXValueAttribute,(__bridge CFTypeRef)@1);waitMS(260);}
    scrollToHeader(trigger);
    CGRect start=CGRectZero, visible=CGRectZero;
    if(!revealTrigger(tag,&start,&visible))return NO;
    snap([tag stringByAppendingString:@"-before"],YES);
    if(hasControl(confirmID)||!cleanClick(previewID))return NO;
    // No scrolling after opening the preview. Confirmation is measured only.
    waitMS(500);snap([tag stringByAppendingString:@"-preview"],YES);
    id edit=elements[@"np.feedback.edit"], text=elements[@"np.feedback.preview-text"], confirm=elements[confirmID];
    if(!edit||!text||!confirm)return NO;
    CGRect clip=clipOf(edit), a=feedbackRect(edit), b=feedbackRect(confirm), c=feedbackRect(text);
    CGRect line=c;line.size.height=MIN(16,c.size.height);
    BOOL content=[readText(text) isEqual:body];
    BOOL together=(body.length<100||c.size.height>clip.size.height)&&!CGRectIsEmpty(a)&&!CGRectIsEmpty(b)&&!CGRectIsEmpty(c)&&
        CGRectContainsRect(clip,a)&&CGRectContainsRect(clip,b)&&!CGRectIntersectsRect(a,b)&&
        CGRectContainsRect(CGRectInset(clip,-1,-1),line)&&!CGRectContainsPoint(b,CGPointMake(CGRectGetMidX(start),CGRectGetMidY(start)));
    logEvent(@"preview",@{@"case":tag,@"trigger":NSStringFromRect(start),@"beforeClip":NSStringFromRect(visible),
        @"clip":NSStringFromRect(clip),@"edit":NSStringFromRect(a),@"confirmation":NSStringFromRect(b),
        @"body":NSStringFromRect(c),@"contentMatches":@(content),@"together":@(together)});
    // Target the exact accessibility object. Do not post any pointer or
    // keyboard events while the confirmation is present.
    AXUIElementRef back=(__bridge AXUIElementRef)edit;
    pid_t pid=0;AXUIElementGetPid(back,&pid);
    NSString *ident=scalar(attr(back,@"AXIdentifier"));
    BOOL approved=pid==app.processIdentifier&&[ident isEqual:@"np.feedback.edit"]&&
        [attr(back,@"AXRole") isEqual:@"AXButton"]&&[attr(back,@"AXDescription") isEqual:@"继续编辑"]&&
        !CGRectIsEmpty(a)&&!CGRectIsEmpty(b)&&!CGRectIntersectsRect(a,b);
    logEvent(@"return-target",@{@"case":tag,@"id":ident,@"pid":@(pid),@"approved":@(approved)});
    if(!approved)return NO;
    // Press exactly once. Removing the preview also destroys this button.
    // Record the AX receipt separately from the resulting observable UI.
    AXError status=AXUIElementPerformAction(back,kAXPressAction);
    if(status!=kAXErrorSuccess)unacknowledged++;
    logEvent(@"return-dispatch",@{@"case":tag,@"status":@(status),@"acknowledged":@(status==kAXErrorSuccess)});
    int stable=0,sample=0;
    while(sample<10&&stable<2) {
        waitMS(160);
        stable=observeReturn(tag,body,++sample)?stable+1:0;
    }
    snap([tag stringByAppendingString:@"-returned"],YES);
    BOOL afterShot=observeReturn(tag,body,++sample);
    BOOL returned=stable>=2&&afterShot;
    logEvent(@"return",@{@"case":tag,@"status":@(status),@"stable":@(stable),@"verified":@(returned)});
    return returned&&content&&together;
}
int main(void){@autoreleasepool{
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    out=env[@"OUT"];candidatePath=[env[@"APP"] stringByResolvingSymlinksInPath];
    NSString *log=[out stringByAppendingPathComponent:@"feedback-events.jsonl"];
    [NSFileManager.defaultManager createFileAtPath:log contents:nil attributes:nil];
    logFile=[NSFileHandle fileHandleForWritingAtPath:log];
    if(!getHost()||!AXIsProcessTrusted()||!CGPreflightPostEventAccess()||!CGPreflightScreenCaptureAccess())return 77;
    logEvent(@"candidate",@{@"pid":@(app.processIdentifier),@"source":env[@"USAGE_SOURCE"]});
    for(int i=0;i<3&&hasControl(@"product-permission-guidance-close");i++)choose(@"product-permission-guidance-close");
    choose(@"main-nav-settings");choose(@"settings-nav-app");
    snap(@"00-settings",YES);
    if(hasControl(previewID))return 77;
    BOOL title=headerClick(@"01-title",44,YES);
    if(!title&&!isEditorOpen()&&!headerClick(@"fallback-chevron",8,YES)){snap(@"blocked-entry",YES);return 1;}
    BOOL space=headerClick(@"02-trailing",-14,NO);
    BOOL arrow=space&&headerClick(@"03-chevron",8,YES);
    NSString *shortText=@"本机预览检查 133";
    NSString *longText=[@"本机长预览检查。请核对每一行的可见范围。\n" stringByPaddingToLength:1250
              withString:@"这段文字仅在隔离环境中检查换行与预览。\n" startingAtIndex:0];
    BOOL shortOK=checkPreview(@"04-short",@"",shortText);
    BOOL longOK=shortOK&&checkPreview(@"05-long",shortText,longText);
    logEvent(@"summary",@{@"title":@(title),@"space":@(space),@"arrow":@(arrow),
        @"short":@(shortOK),@"long":@(longOK),@"longAttempted":@(shortOK),@"unacknowledged":@(unacknowledged)});
    snap(@"06-end",YES);CFRelease(root);
    return title&&space&&arrow&&shortOK&&longOK ? 0 : 1;
}}
OBJC
xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$tmp/review.m" -o "$tmp/review"
codesign --verify --deep --strict "$APP"
open "$APP"
sleep 2
open "$APP"
sleep 1
"$tmp/review"
