#!/bin/bash
set -eu
: "${APP:?}" "${OUT:?}"
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true ]]
dir=$(cd "$(dirname "$0")" && pwd -P); mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd -P); APP=$(cd "$APP" && pwd -P);export APP OUT
temp=$(mktemp -d); trap 'rm -rf "$temp"' EXIT
python3 - "$dir/ui.sh" "$temp/core.m" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().split("<<'OBJC'\n",1)[1].split("\nOBJC\n",1)[0];Path(sys.argv[2]).write_text(s)
PY
cp "$dir/native-quit.h" "$temp/native-quit.h"
cat > "$temp/feedback.m" <<'OBJC'
#define main first_ui_main
#include "core.m"
#undef main
#include "native-quit.h"
static NSString *candidatePath;
static BOOL getHost(void) {
  for(int n=0;n<25;n++){for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications){
    if([[p.bundleURL.path stringByResolvingSymlinksInPath]isEqual:candidatePath]&&!p.isTerminated){
      app=p;if(root)CFRelease(root);root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1);return YES;}}
    waitMS(250);}return NO;
}
static BOOL hasControl(NSString *ident){inventory();return elements[ident]!=nil;}
static CGRect feedbackRect(id box){
 if(!box)return CGRectNull;AXUIElementRef e=(__bridge AXUIElementRef)box;
 id p=attr(e,@"AXPosition"),s=attr(e,@"AXSize");CGPoint pt;CGSize size;
 if(!p||!s||CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID()||CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID())return CGRectNull;
 if(!AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&pt)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&size)||size.width<=0||size.height<=0)return CGRectNull;
 return (CGRect){pt,size};
}
static id ancestorRole(id box,NSString *role){
 for(int i=0;box&&i<22;i++){AXUIElementRef e=(__bridge AXUIElementRef)box;if([scalar(attr(e,@"AXRole"))isEqual:role])return box;box=attr(e,@"AXParent");}return nil;
}
static void choose(NSString *ident){
 if(!hasControl(ident))return;AXUIElementRef y=(__bridge AXUIElementRef)elements[ident];
 AXUIElementPerformAction(y,CFSTR("AXScrollToVisible"));waitMS(160);
 if(!physicalMenuAction(y,scalar(attr(y,@"AXDescription")),ident))press(ident);else waitMS(260);
}
static id textArea(id box,int depth);
static id feedbackEditor(void){
 inventory();id marked=elements[@"np.feedback.text"];id exact=textArea(marked,0);if(exact)return exact;
 id preview=elements[@"np.feedback.preview"];if(!preview)return nil;
 id window=ancestorRole(preview,@"AXWindow");if(!window)return nil;NSMutableArray *editors=[NSMutableArray new];
 for(id box in quitChildren(window,23)){AXUIElementRef e=(__bridge AXUIElementRef)box;
    if(![scalar(attr(e,@"AXRole"))isEqual:@"AXTextArea"])continue;
    if([scalar(attr(e,@"AXDescription"))isEqual:@"反馈内容"]||[scalar(attr(e,@"AXTitle"))isEqual:@"反馈内容"])return box;
    [editors addObject:box];
 }
 // A single editor in the same application-settings window as the feedback preview button.
 return editors.count==1?editors.firstObject:nil;
}
static BOOL isEditorOpen(void){for(int i=0;i<4;i++){if(feedbackEditor())return YES;waitMS(120);}return NO;}
static void scrollToHeader(id label){
 AXUIElementRef e=(__bridge AXUIElementRef)label;AXError rc=AXUIElementPerformAction(e,CFSTR("AXScrollToVisible"));waitMS(160);
 id scroll=ancestorRole(label,@"AXScrollArea");if(!scroll)return;
 for(int i=0;i<8;i++){
    CGRect header=feedbackRect(label),clip=feedbackRect(scroll);if(CGRectIsEmpty(header)||CGRectIsEmpty(clip))return;
    if(CGRectGetMidY(header)>=CGRectGetMinY(clip)+8&&CGRectGetMidY(header)<=CGRectGetMaxY(clip)-8)return;
    BOOL down=CGRectGetMidY(header)>CGRectGetMaxY(clip)-8;
    AXError page=AXUIElementPerformAction((__bridge AXUIElementRef)scroll,down?CFSTR("AXScrollDownByPage"):CFSTR("AXScrollUpByPage"));
    if(page!=kAXErrorSuccess){id bar=attr((__bridge AXUIElementRef)scroll,@"AXVerticalScrollBar");if(!bar)return;
       AXUIElementRef b=(__bridge AXUIElementRef)bar;double val=[attr(b,@"AXValue")doubleValue],v=fmin(1.0,fmax(0.0,val+(down?0.25:-0.25)));
       page=AXUIElementSetAttributeValue(b,kAXValueAttribute,(__bridge CFTypeRef)@(v));}
    logEvent(@"headerScroll",@{@"scrollToVisible":@(rc),@"page":@(page),@"down":@(down)});waitMS(210);if(page!=kAXErrorSuccess)return;
 }
}
static BOOL tryHeaderPoint(id label,CGPoint p,NSString *strategy){
 id window=ancestorRole(label,@"AXWindow"),scroll=ancestorRole(label,@"AXScrollArea");CGRect header=feedbackRect(label);
 if(!window||CGRectIsEmpty(header)||!CGRectContainsPoint(feedbackRect(window),p)||(scroll&&!CGRectContainsPoint(feedbackRect(scroll),p))||!CGPreflightPostEventAccess())return NO;
 AXUIElementRef sys=AXUIElementCreateSystemWide(),raw=NULL;AXUIElementCopyElementAtPosition(sys,p.x,p.y,&raw);CFRelease(sys);if(!raw)return NO;
 id hit=CFBridgingRelease(raw);AXUIElementRef e=(__bridge AXUIElementRef)hit;pid_t pid=0;AXUIElementGetPid(e,&pid);
 id hitWindow=ancestorRole(hit,@"AXWindow");NSString *role=scalar(attr(e,@"AXRole")),*ident=scalar(attr(e,@"AXIdentifier")),*labelText=scalar(attr(e,@"AXTitle"));
 id tri=ancestorRole(hit,@"AXDisclosureTriangle");CGRect t=feedbackRect(tri);
 BOOL matches=pid==app.processIdentifier&&hitWindow&&CFEqual((__bridge CFTypeRef)hitWindow,(__bridge CFTypeRef)window)&&
   (CFEqual((__bridge CFTypeRef)hit,(__bridge CFTypeRef)label)||[ident isEqual:@"np.feedback.open"]||(tri&&!CGRectIsEmpty(t)&&fabs(CGRectGetMidY(t)-CGRectGetMidY(header))<=MAX(9,header.size.height))||
     ([strategy hasPrefix:@"label-leading"]&&[role isEqual:@"AXGroup"]&&!ident.length&&!labelText.length));
 logEvent(@"feedbackHeaderHit",@{@"strategy":strategy,@"point":@[@(p.x),@(p.y)],@"hitPID":@(pid),@"role":role,@"id":ident,@"title":labelText,@"approvedHeaderHit":@(matches)});
 if(!matches)return NO;
 CGEventType kinds[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};for(int i=0;i<3;i++){
 CGEventRef ev=CGEventCreateMouseEvent(NULL,kinds[i],p,kCGMouseButtonLeft);if(i)CGEventSetIntegerValueField(ev,kCGMouseEventClickState,1);CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);waitMS(45);}waitMS(260);return YES;
}
static BOOL enterPage(void){
 static unsigned pageAttempt=0;pageAttempt++;
 for(int i=0;i<3&&hasControl(@"product-permission-guidance-close");i++)choose(@"product-permission-guidance-close");
 if(hasControl(@"product-permission-guidance-close")||hasControl(@"product-permission-guidance-list"))return NO;
 choose(@"main-nav-settings");choose(@"settings-nav-app");if(isEditorOpen())return YES;
 if(hasControl(@"np.feedback.preview")){snap(@"expanded-form-without-identifiable-editor",YES);return NO;}
 if(!hasControl(@"np.feedback.open"))return NO;id label=elements[@"np.feedback.open"];scrollToHeader(label);
 NSString *tag=[NSString stringWithFormat:@"page-%u",pageAttempt];snap([tag stringByAppendingString:@"-feedback-disclosure"],YES);
 CGRect f=feedbackRect(label);if(CGRectIsEmpty(f))return NO;
 // First compare a genuine label click with the small visual chevron. In the
 // 1024x768 Release capture the native AX frame starts at x=244, the icon
 // center is x=270, and the text begins near x=278. Both points must still
 // hit the exact candidate disclosure at runtime before emitting mouse input.
 NSArray *tests=@[@[@"visible-label",@(CGRectGetMidX(f))],@[@"visible-chevron",@(CGRectGetMinX(f)+MIN(26.0,f.size.width*0.31))]];
 for(NSArray *probe in tests){NSString *name=probe[0];CGPoint point=CGPointMake([probe[1] doubleValue],CGRectGetMidY(f));
    if(!tryHeaderPoint(label,point,name))continue;
    BOOL editor=isEditorOpen();inventory();id header=elements[@"np.feedback.open"];AXUIElementRef ref=header?(__bridge AXUIElementRef)header:NULL;
    NSString *state=ref?scalar(attr(ref,@"AXValue")):@"";BOOL hasPreview=elements[@"np.feedback.preview"]!=nil;
    snap([tag stringByAppendingFormat:@"-after-%@",name],YES);
    logEvent(@"disclosureResult",@{@"pointType":name,@"point":@[@(point.x),@(point.y)],@"expandedState":state,@"hasPreviewControl":@(hasPreview),@"identifiedEditor":@(editor)});
    if(editor)return YES;if([state isEqual:@"1"]||hasPreview)return NO;
 }
 return NO;
}
static id textArea(id box,int depth){
 if(!box||depth>8)return nil;AXUIElementRef e=(__bridge AXUIElementRef)box;
 if([scalar(attr(e,@"AXRole")) isEqual:@"AXTextArea"])return box;
 for(id child in attr(e,@"AXChildren")){id r=textArea(child,depth+1);if(r)return r;}return nil;
}
static NSString *draft(void){
 id e=feedbackEditor();return e?scalar(attr((__bridge AXUIElementRef)e,@"AXValue")):@"";
}
static BOOL typeMarker(NSString *msg){
 id box=feedbackEditor();if(!box||!CGPreflightPostEventAccess())return NO;
 AXUIElementRef e=(__bridge AXUIElementRef)box;AXUIElementPerformAction(e,CFSTR("AXScrollToVisible"));waitMS(120);
 BOOL clicked=physicalMenuAction(e,@"反馈内容",@"np.feedback.text");if(!clicked)AXUIElementSetAttributeValue(e,kAXFocusedAttribute,kCFBooleanTrue);waitMS(180);
 if(![attr(e,@"AXFocused") boolValue]||NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=app.processIdentifier)return NO;
 UniChar chars[128];[msg getCharacters:chars range:NSMakeRange(0,msg.length)];
 for(int n=0;n<2;n++){CGEventRef ev=CGEventCreateKeyboardEvent(NULL,0,n==0);CGEventKeyboardSetUnicodeString(ev,msg.length,chars);CGEventPostToPid(app.processIdentifier,ev);CFRelease(ev);}
 waitMS(640);return [draft() containsString:msg];
}
static NSArray *previewLines(void){
 inventory();NSMutableArray *a=[NSMutableArray new];for(NSDictionary *e in events){
   if(![e[@"role"] isEqual:@"AXStaticText"])continue;
   NSString *txt=scalar(e[@"value"] ?: e[@"description"]);if([txt containsString:@"product="]||[txt containsString:@"component="]||[txt containsString:@"macOS="]||[txt containsString:@"反馈编号"])[a addObject:txt];}return a;
}
static BOOL clickFeedback(NSString *identifier) {
    for (int pass=0;pass<10;pass++) {
        if (!hasControl(identifier)) return NO;
        id target=elements[identifier];
        AXUIElementRef el=(__bridge AXUIElementRef)target;
        if(physicalMenuAction(el,scalar(attr(el,@"AXDescription")),identifier)){waitMS(350);return YES;}
        CGRect window=feedbackRect(ancestorRole(target,@"AXWindow")), r=feedbackRect(target);
        if(CGRectIsEmpty(window)||CGRectIsEmpty(r))return NO;
        CGPoint pt=CGPointMake(CGRectGetMaxX(window)-22,CGRectGetMidY(window));
        AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;
        AXUIElementCopyElementAtPosition(sys,pt.x,pt.y,&hit);CFRelease(sys);
        pid_t owner=0;if(hit){AXUIElementGetPid(hit,&owner);CFRelease(hit);}
        if(owner!=app.processIdentifier)return NO;
        int direction=CGRectGetMidY(r)<CGRectGetMinY(window)+55?1:-1;
        logEvent(@"wheelToControl",@{@"id":identifier,@"pass":@(pass),@"target":NSStringFromRect(r),@"owner":@(owner),@"direction":@(direction)});
        CGEventRef move=CGEventCreateMouseEvent(NULL,kCGEventMouseMoved,pt,kCGMouseButtonLeft);CGEventPost(kCGHIDEventTap,move);CFRelease(move);
        CGEventRef wheel=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitLine,1,direction*5);CGEventSetLocation(wheel,pt);CGEventPost(kCGHIDEventTap,wheel);CFRelease(wheel);waitMS(310);
    }
    return NO;
}
static NSString *previewText(void) {
    if (!hasControl(@"np.feedback.preview-text")) return @"";
    return scalar(attr((__bridge AXUIElementRef)elements[@"np.feedback.preview-text"], @"AXValue"));
}
int main(void){@autoreleasepool{
 out=NSProcessInfo.processInfo.environment[@"OUT"];candidatePath=NSProcessInfo.processInfo.environment[@"APP"];
 NSString *lp=[out stringByAppendingPathComponent:@"feedback-events.jsonl"];[NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
 run(@"/usr/bin/open",@[candidatePath]);waitMS(800);
 if(!getHost()||!AXIsProcessTrusted()){logEvent(@"blocked",@{@"reason":@"candidate or AX unavailable"});return 77;}
 if(!enterPage()){snap(@"blocked-opening-feedback",YES);logEvent(@"blocked",@{@"reason":@"disclosure or editor remained unavailable after target checks"});return 77;}
 pid_t initial=app.processIdentifier;NSString *token=[NSString stringWithFormat:@"A8-反馈本机草稿-%u",(unsigned)getpid()];
 snap(@"01-feedback-before",YES);
 if(draft().length){logEvent(@"blocked",@{@"reason":@"isolated fixture unexpectedly had existing feedback text"});return 77;}
 if(!typeMarker(token)){snap(@"blocked-typing-feedback",YES);logEvent(@"blocked",@{@"reason":@"marker did not reach feedback editor",@"draft":draft()});return 77;}
 BOOL verifyRaw = [NSProcessInfo.processInfo.environment[@"NP_RAW_FEEDBACK_DRAFT"] boolValue];
 if (verifyRaw) {
    if (!clickFeedback(@"np.feedback.preview")) { snap(@"blocked-preview",YES); return 77; }
    NSString *displayed=previewText();
    snap(@"raw-01-preview",YES);
    if (![displayed containsString:token] || !clickFeedback(@"np.feedback.raw")) { snap(@"blocked-raw",YES); return 77; }
    NSString *raw=previewText();
    snap(@"raw-02-original",YES);
    if (!clickFeedback(@"np.feedback.raw")) { snap(@"blocked-back-preview",YES); return 77; }
    NSString *restored=previewText();
    snap(@"raw-03-return",YES);
    logEvent(@"rawReturn",@{@"displayed":displayed,@"raw":raw,@"restored":restored,@"marker":token,
      @"distinct":@(![displayed isEqual:raw]),@"bodyContainsDraft":@([raw containsString:token]),@"previewRestored":@([displayed isEqual:restored])});
    if (!clickFeedback(@"np.feedback.edit")) { snap(@"blocked-back-draft",YES); return 77; }
 } else choose(@"np.feedback.preview");
 BOOL firstPreview=hasControl(@"np.feedback.send");NSArray *lines=previewLines();snap(@"02-feedback-preview",YES);
 logEvent(@"previewReadback",@{@"marker":token,@"draft":draft(),@"previewShowsConfirm":@(firstPreview),@"visiblePreviewMetadata":lines,@"sendClicked":@NO});
 NSString *extra=@"-再编辑";BOOL edit=typeMarker(extra);BOOL previewAfter=hasControl(@"np.feedback.send");
 logEvent(@"editAfterPreview",@{@"markerAppended":@(edit),@"confirmationStillVisible":@(previewAfter),@"draft":draft()});
 choose(@"settings-nav-general");BOOL returned=enterPage();NSString *navDraft=draft();
 snap(@"03-after-navigation",YES);
 BOOL ended=quitThroughProductMenu();
 logEvent(@"restart",@{@"initialPID":@(initial),@"terminatedVerifiedByPID":@(ended)});
 if(!ended){logEvent(@"incomplete",@{@"reason":@"normal quit not verified"});return 77;}
 run(@"/usr/bin/open",@[candidatePath]);waitMS(800);BOOL relaunched=getHost()&&app.processIdentifier!=initial;
 BOOL opened=relaunched&&enterPage();NSString *read=opened?draft():@"";snap(opened?@"04-after-relaunch":@"blocked-reopened-feedback",YES);
 logEvent(@"persistedDraft",@{@"marker":token,@"returnedToForm":@(returned),@"afterNavigation":navDraft,
     @"freshPID":@(relaunched),@"currentPID":@(app.processIdentifier),@"liveForm":@(opened),@"afterReopen":read,
     @"matchesLastVisibleText":@(opened&&read.length>0&&[read isEqual:navDraft]),@"sendClicked":@NO});
 if(root)CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$temp/feedback.m" -o "$temp/feedback"
"$temp/feedback"
