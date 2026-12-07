#!/bin/bash
set -eu
: "${APP:?}" "${OUT:?}"
[[ $(uname -s) == Darwin && ${GITHUB_ACTIONS:-} == true ]]
dir=$(cd "$(dirname "$0")" && pwd -P); mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd -P); APP=$(cd "$APP" && pwd -P);export APP OUT
temp=$(mktemp -d);trap 'rm -rf "$temp"' EXIT
python3 - "$dir/ui.sh" "$temp/core.m" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().split("<<'OBJC'\n",1)[1].split("\nOBJC\n",1)[0];Path(sys.argv[2]).write_text(s)
PY
cat > "$temp/task.m" <<'OBJC'
#define main first_ui_main
#include "core.m"
#undef main
static NSString *bundlePath;
static BOOL owned(void){return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==app.processIdentifier&&!app.terminated;}
static BOOL relink(void){for(int n=0;n<28;n++){for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications){
 if([[p.bundleURL.path stringByResolvingSymlinksInPath]isEqual:bundlePath]&&!p.terminated){app=p;if(root)CFRelease(root);root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1);return YES;}}waitMS(250);}return NO;}
static void nav(NSString *ident){inventory();if(elements[ident])press(ident);}
static NSString *fieldVal(NSString *ident){inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[ident];return f?scalar(attr(f,@"AXValue")):@"";}
static BOOL focusField(NSString *ident){
 inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[ident];if(!f)return NO;
 AXUIElementSetAttributeValue(f,kAXFocusedAttribute,kCFBooleanTrue);waitMS(150);return owned()&&[attr(f,@"AXFocused") boolValue];
}
static void keyCode(int code,CGEventFlags flags){for(int n=0;n<2;n++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,n==0);CGEventSetFlags(e,flags);CGEventPostToPid(app.processIdentifier,e);CFRelease(e);waitMS(30);}}
static void input(NSString *text){UniChar c[80];[text getCharacters:c range:NSMakeRange(0,text.length)];for(int n=0;n<2;n++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,0,n==0);CGEventKeyboardSetUnicodeString(e,text.length,c);CGEventPostToPid(app.processIdentifier,e);CFRelease(e);}waitMS(290);}
static BOOL clearQuery(void){if(!fieldVal(@"tasks-search").length)return YES;if(!focusField(@"tasks-search"))return NO;keyCode(0,kCGEventFlagMaskCommand);keyCode(51,0);waitMS(250);return !fieldVal(@"tasks-search").length;}
static BOOL pointerAdd(void){
 inventory();AXUIElementRef e=(__bridge AXUIElementRef)elements[@"tasks-add"];if(!e)return NO;
 id p=attr(e,@"AXPosition"),s=attr(e,@"AXSize");CGPoint o;CGSize z;if(!p||!s||!AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&o)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&z))return NO;
 CGPoint c=CGPointMake(o.x+z.width/2,o.y+z.height/2);AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;
 AXError rc=AXUIElementCopyElementAtPosition(sys,c.x,c.y,&hit);CFRelease(sys);if(rc!=kAXErrorSuccess||!hit)return NO;
 id b=CFBridgingRelease(hit);BOOL match=NO;NSMutableArray *chain=[NSMutableArray new];for(int i=0;b&&i<10;i++){AXUIElementRef x=(__bridge AXUIElementRef)b;NSString *ident=scalar(attr(x,@"AXIdentifier"));[chain addObject:ident];
     if(CFEqual(x,e)||[ident isEqual:@"tasks-add"]){match=YES;break;}b=attr(x,@"AXParent");}
 logEvent(@"addHit",@{@"match":@(match),@"chain":chain,@"center":@[@(c.x),@(c.y)]});if(!match||!owned())return NO;
 CGEventType modes[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};for(int i=0;i<3;i++){CGEventRef ev=CGEventCreateMouseEvent(NULL,modes[i],c,kCGMouseButtonLeft);if(i>0)CGEventSetIntegerValueField(ev,kCGMouseEventClickState,1);CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);waitMS(50);}waitMS(480);return YES;
}
static void enterTasks(void){nav(@"product-permission-guidance-close");nav(@"main-nav-modules");inventory();AXUIElementRef sw=(__bridge AXUIElementRef)elements[@"module-enabled-com.holdsnow.nearpane.tasks"];
 if(sw&&[scalar(attr(sw,@"AXValue")) isEqual:@"0"]){nav(@"module-enabled-com.holdsnow.nearpane.tasks");waitMS(450);}
 nav(@"main-nav-library");nav(@"settings-nav-tasksArchive");}
static NSArray *ids(void){return keys(@"task-board-editor-");}
static NSArray *diff(NSArray *after,NSArray *before){NSMutableArray *v=[after mutableCopy];[v removeObjectsInArray:before];return v;}
static void compact(void){for(id b in attr(root,@"AXWindows")){AXUIElementRef w=(__bridge AXUIElementRef)b;if(![scalar(attr(w,@"AXTitle")) isEqual:@"Nearpane"])continue;
 CGPoint origin=CGPointMake(3,50);CGSize size=CGSizeMake(720,600);AXValueRef p=AXValueCreate(kAXValueCGPointType,&origin),s=AXValueCreate(kAXValueCGSizeType,&size);
 AXError a=AXUIElementSetAttributeValue(w,kAXSizeAttribute,s),c=AXUIElementSetAttributeValue(w,kAXPositionAttribute,p);CFRelease(p);CFRelease(s);waitMS(450);
 logEvent(@"separateMainWindowAndPanel",@{@"resize":@(a),@"move":@(c),@"windows":winList()});break;}}
static int block(NSString *reason){logEvent(@"blocked",@{@"reason":reason});return 77;}
int main(void){@autoreleasepool{
 out=NSProcessInfo.processInfo.environment[@"OUT"];bundlePath=NSProcessInfo.processInfo.environment[@"APP"];
 NSString *lp=[out stringByAppendingPathComponent:@"release-task-filter.jsonl"];[NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
 run(@"/usr/bin/open",@[bundlePath]);waitMS(800);if(!relink()||!AXIsProcessTrusted()||!CGPreflightPostEventAccess())return block(@"no candidate or real input access");
 enterTasks();compact();if(!clearQuery())return block(@"could not prepare unfiltered task list");
 NSArray *initial=ids();if(!pointerAdd())return block(@"cannot route physical click to unfiltered add");
 NSArray *delta=diff(ids(),initial);if(delta.count!=1)return block(@"baseline creation produced no single observable UUID");NSString *editor=delta[0];NSString *marker=[NSString stringWithFormat:@"A8-FILTER-%u",(unsigned)getpid()];
 if(!focusField(editor))return block(@"new task editor did not take focus");input(marker);if(![fieldVal(editor) isEqual:marker])return block(@"new task did not read back");
 if(!focusField(@"tasks-search"))return block(@"search field did not take focus");input(marker);if(![fieldVal(@"tasks-search") isEqual:marker])return block(@"cannot set task query");
 NSArray *prior=ids();snap(@"01-filter-before-add",YES);if(!pointerAdd())return block(@"cannot route physical click to filtered add");
 NSArray *after=ids();snap(@"02-filter-after-add",YES);if(!clearQuery())return block(@"cannot clear task query");NSArray *all=ids();NSArray *created=diff(all,[initial arrayByAddingObject:editor]);
 NSString *blankID=created.count==1?created.firstObject:@"";NSString *blankText=blankID.length?fieldVal(blankID):@"";
 logEvent(@"filteredCreate",@{@"unfilteredInitial":initial,@"knownEditor":editor,@"query":marker,@"visibleBefore":prior,@"visibleAfterClick":after,@"visibleAfterClearing":all,@"newUUIDs":created,@"newText":blankText});
 if(focusField(@"tasks-search")){input(marker);if([fieldVal(@"tasks-search") isEqual:marker]&&focusField(editor)){keyCode(0,kCGEventFlagMaskCommand);NSMutableArray *trace=[NSMutableArray new];
  for(NSString *ch in @[@"z",@"e",@"d"]){if(!owned())break;input(ch);id focused=attr(root,@"AXFocusedUIElement");AXUIElementRef f=focused?(__bridge AXUIElementRef)focused:NULL;
    [trace addObject:@{@"key":ch,@"visibleEditors":ids(),@"focusID":f?scalar(attr(f,@"AXIdentifier")):@"",@"focusRole":f?scalar(attr(f,@"AXRole")):@"",@"query":fieldVal(@"tasks-search")}];}
  BOOL cleared=clearQuery();logEvent(@"filteredRewrite",@{@"editor":editor,@"intended":@"zed",@"trace":trace,@"unfiltered":@(cleared),@"body":fieldVal(editor)});}}
 snap(@"03-before-restart",YES);pid_t former=app.processIdentifier;[app terminate];for(int i=0;i<40&&!app.terminated;i++)waitMS(200);if(!app.terminated)return block(@"normal quit not verified");
 run(@"/usr/bin/open",@[bundlePath]);waitMS(750);if(!relink()||app.processIdentifier==former)return block(@"fresh host not observed");enterTasks();clearQuery();NSArray *afterRestart=ids();
 logEvent(@"persistedRows",@{@"oldPID":@(former),@"newPID":@(app.processIdentifier),@"visibleIDs":afterRestart,@"filteredNewSurvives":@(blankID.length&&[afterRestart containsObject:blankID]),@"bodyAfterRestart":fieldVal(editor)});
 snap(@"04-after-restart",YES);CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$temp/task.m" -o "$temp/task"
"$temp/task"
