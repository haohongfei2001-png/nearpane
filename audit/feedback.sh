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
cat > "$temp/feedback.m" <<'OBJC'
#define main first_ui_main
#include "core.m"
#undef main
static NSString *candidatePath;
static BOOL getHost(void) {
  for(int n=0;n<25;n++){for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications){
    if([[p.bundleURL.path stringByResolvingSymlinksInPath]isEqual:candidatePath]&&!p.isTerminated){
      app=p;if(root)CFRelease(root);root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1);return YES;}}
    waitMS(250);}return NO;
}
static BOOL hasControl(NSString *ident){inventory();return elements[ident]!=nil;}
static void choose(NSString *ident) {
 if(!hasControl(ident))return;
 AXUIElementRef y=(__bridge AXUIElementRef)elements[ident];AXUIElementPerformAction(y,CFSTR("AXScrollToVisible"));waitMS(80);press(ident);
}
static BOOL enterPage(void){
  choose(@"product-permission-guidance-close");choose(@"main-nav-settings");choose(@"settings-nav-app");
  if(!hasControl(@"np.feedback.text"))choose(@"np.feedback.open");
  for(int i=0;i<10;i++){if(hasControl(@"np.feedback.text"))return YES;waitMS(200);}return NO;
}
static id textArea(id box,int depth){
 if(!box||depth>8)return nil;AXUIElementRef e=(__bridge AXUIElementRef)box;
 if([scalar(attr(e,@"AXRole")) isEqual:@"AXTextArea"])return box;
 for(id child in attr(e,@"AXChildren")){id r=textArea(child,depth+1);if(r)return r;}return nil;
}
static NSString *draft(void){
 inventory();id e=textArea(elements[@"np.feedback.text"],0) ?: elements[@"np.feedback.text"];return e?scalar(attr((__bridge AXUIElementRef)e,@"AXValue")):@"";
}
static BOOL typeMarker(NSString *msg){
 inventory();id box=textArea(elements[@"np.feedback.text"],0) ?: elements[@"np.feedback.text"];if(!box||!CGPreflightPostEventAccess())return NO;
 AXUIElementRef e=(__bridge AXUIElementRef)box;AXUIElementSetAttributeValue(e,kAXFocusedAttribute,kCFBooleanTrue);waitMS(180);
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
int main(void){@autoreleasepool{
 out=NSProcessInfo.processInfo.environment[@"OUT"];candidatePath=NSProcessInfo.processInfo.environment[@"APP"];
 NSString *lp=[out stringByAppendingPathComponent:@"feedback-events.jsonl"];[NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
 run(@"/usr/bin/open",@[candidatePath]);waitMS(800);
 if(!getHost()||!AXIsProcessTrusted()||!enterPage()){logEvent(@"blocked",@{@"reason":@"candidate, AX, or product feedback editor unavailable"});return 77;}
 pid_t initial=app.processIdentifier;NSString *token=[NSString stringWithFormat:@"A8-反馈本机草稿-%u",(unsigned)getpid()];
 snap(@"01-feedback-before",YES);
 if(draft().length){logEvent(@"blocked",@{@"reason":@"isolated fixture unexpectedly had existing feedback text"});return 77;}
 if(!typeMarker(token)){logEvent(@"blocked",@{@"reason":@"marker did not reach feedback editor",@"draft":draft()});return 77;}
 choose(@"np.feedback.preview");BOOL firstPreview=hasControl(@"np.feedback.send");NSArray *lines=previewLines();snap(@"02-feedback-preview",YES);
 logEvent(@"previewReadback",@{@"marker":token,@"draft":draft(),@"previewShowsConfirm":@(firstPreview),@"visiblePreviewMetadata":lines,@"sendClicked":@NO});
 NSString *extra=@"-再编辑";BOOL edit=typeMarker(extra);BOOL previewAfter=hasControl(@"np.feedback.send");
 logEvent(@"editAfterPreview",@{@"markerAppended":@(edit),@"confirmationStillVisible":@(previewAfter),@"draft":draft()});
 choose(@"settings-nav-general");BOOL returned=enterPage();NSString *navDraft=draft();
 snap(@"03-after-navigation",YES);
 BOOL req=[app terminate];for(int i=0;i<45&&!app.isTerminated;i++)waitMS(180);BOOL ended=app.isTerminated;
 logEvent(@"restart",@{@"initialPID":@(initial),@"requestAccepted":@(req),@"terminated":@(ended)});
 if(!ended){logEvent(@"incomplete",@{@"reason":@"normal quit not verified"});return 77;}
 run(@"/usr/bin/open",@[candidatePath]);waitMS(800);BOOL relaunched=getHost()&&app.processIdentifier!=initial;
 BOOL opened=relaunched&&enterPage();NSString *read=opened?draft():@"";if(opened)snap(@"04-after-relaunch",YES);
 logEvent(@"persistedDraft",@{@"marker":token,@"returnedToForm":@(returned),@"afterNavigation":navDraft,
     @"freshPID":@(relaunched),@"currentPID":@(app.processIdentifier),@"liveForm":@(opened),@"afterReopen":read,
     @"matchesLastVisibleText":@(opened&&read.length>0&&[read isEqual:navDraft]),@"sendClicked":@NO});
 if(root)CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$temp/feedback.m" -o "$temp/feedback"
"$temp/feedback"
