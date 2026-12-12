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
static BOOL checkPreview(NSString *tag,NSString *prior,NSString *body) {
    if (hasControl(confirmID)||elements[@"np.feedback.edit"]||elements[@"np.feedback.preview-text"])return NO;
    id box=feedbackEditor(); if(!box||![readText(box) isEqual:prior])return NO;
    AXUIElementRef e=(__bridge AXUIElementRef)box;
    AXUIElementPerformAction(e,CFSTR("AXScrollToVisible"));waitMS(150);
    if(!physicalMenuAction(e,@"反馈内容",@"np.feedback.text"))AXUIElementSetAttributeValue(e,kAXFocusedAttribute,kCFBooleanTrue);
    waitMS(180);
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
    CGRect start=feedbackRect(trigger), visible=clipOf(trigger);
    if(CGRectIsEmpty(start)||!CGRectContainsRect(visible,start))return NO;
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
    if(![attr(back,@"AXIdentifier") isEqual:@"np.feedback.edit"] ||
       AXUIElementPerformAction(back,kAXPressAction)!=kAXErrorSuccess)return NO;
    waitMS(550);snap([tag stringByAppendingString:@"-returned"],YES);
    id input=feedbackEditor();
    BOOL preserved=[readText(input) isEqual:body]&&!hasControl(confirmID)&&!elements[@"np.feedback.preview-text"];
    BOOL focused=input&&[attr((__bridge AXUIElementRef)input,@"AXFocused") boolValue];
    logEvent(@"return",@{@"case":tag,@"draftPreserved":@(preserved),@"focused":@(focused)});
    return preserved&&focused&&content&&together;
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
    BOOL longOK=checkPreview(@"05-long",shortText,longText);
    logEvent(@"summary",@{@"title":@(title),@"space":@(space),@"arrow":@(arrow),
        @"short":@(shortOK),@"long":@(longOK)});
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
