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
cp "$dir/native-quit.h" "$temp/native-quit.h"
cat > "$temp/task.m" <<'OBJC'
#define main first_ui_main
#include "core.m"
#undef main
#include "native-quit.h"
static NSString *bundlePath;
static NSString *controlEditorID;
static BOOL dismissGuidance(NSString *phase){
 for(int i=0;i<4;i++){inventory();AXUIElementRef btn=(__bridge AXUIElementRef)elements[@"product-permission-guidance-close"];
    BOOL list=elements[@"product-permission-guidance-list"]!=nil;
    if(!btn&&!list){logEvent(@"guideGone",@{@"phase":phase,@"attempt":@(i),@"windows":winList()});
       if(i>0)snap([@"guide-dismissed-" stringByAppendingString:phase],YES);return YES;}
    if(!btn)break;
    BOOL mouse=physicalMenuAction(btn,@"稍后",@"product-permission-guidance-close");AXError rc=mouse?kAXErrorSuccess:AXUIElementPerformAction(btn,kAXPressAction);
    logEvent(@"dismissGuide",@{@"phase":phase,@"attempt":@(i+1),@"mouse":@(mouse),@"axStatus":@(rc)});waitMS(400);
 }
 snap([@"guide-remained-" stringByAppendingString:phase],YES);return NO;
}
static BOOL owned(void){return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==app.processIdentifier&&!app.terminated;}
static BOOL relink(void){for(int n=0;n<28;n++){for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications){
 if([[p.bundleURL.path stringByResolvingSymlinksInPath]isEqual:bundlePath]&&!p.terminated){app=p;if(root)CFRelease(root);root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1);return YES;}}waitMS(250);}return NO;}
static void nav(NSString *ident){inventory();if(elements[ident])press(ident);}
static NSString *fieldVal(NSString *ident){inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[ident];return f?scalar(attr(f,@"AXValue")):@"";}
static BOOL focusField(NSString *ident){
 inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[ident];if(!f||elements[@"product-permission-guidance-close"]||elements[@"product-permission-guidance-list"])return NO;
 NSString *label=scalar(attr(f,@"AXDescription"));BOOL mouse=physicalMenuAction(f,label,ident);waitMS(120);
 id focused=attr(root,@"AXFocusedUIElement");AXUIElementRef e=focused?(__bridge AXUIElementRef)focused:NULL;
 NSString *actual=e?scalar(attr(e,@"AXIdentifier")):@"";
 BOOL valid=mouse&&owned()&&([attr(f,@"AXFocused") boolValue]||[actual isEqual:ident]);
 logEvent(@"editorPointerFocus",@{@"intended":ident,@"mouseVerified":@(mouse),@"focusedID":actual,@"confirmed":@(valid)});return valid;
}
static void keyCode(int code,CGEventFlags flags){for(int n=0;n<2;n++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,n==0);CGEventSetFlags(e,flags);CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(30);}}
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
static void enterTasks(void){dismissGuidance(@"before-module");nav(@"main-nav-modules");inventory();AXUIElementRef sw=(__bridge AXUIElementRef)elements[@"module-enabled-com.holdsnow.nearpane.tasks"];
 if(sw&&[scalar(attr(sw,@"AXValue")) isEqual:@"0"]){nav(@"module-enabled-com.holdsnow.nearpane.tasks");waitMS(450);}
 dismissGuidance(@"after-enable");nav(@"main-nav-library");nav(@"settings-nav-tasksArchive");}
static NSArray *ids(void){return keys(@"task-board-editor-");}
static NSArray *diff(NSArray *after,NSArray *before){NSMutableArray *v=[after mutableCopy];[v removeObjectsInArray:before];return v;}
static void compact(void){for(id b in attr(root,@"AXWindows")){AXUIElementRef w=(__bridge AXUIElementRef)b;if(![scalar(attr(w,@"AXTitle")) isEqual:@"Nearpane"])continue;
 CGPoint origin=CGPointMake(3,50);CGSize size=CGSizeMake(720,600);AXValueRef p=AXValueCreate(kAXValueCGPointType,&origin),s=AXValueCreate(kAXValueCGSizeType,&size);
 AXError a=AXUIElementSetAttributeValue(w,kAXSizeAttribute,s),c=AXUIElementSetAttributeValue(w,kAXPositionAttribute,p);CFRelease(p);CFRelease(s);waitMS(450);
 logEvent(@"separateMainWindowAndPanel",@{@"resize":@(a),@"move":@(c),@"windows":winList()});break;}}
static void matchingRows(id obj,NSSet *wanted,NSMutableArray *output){
 if([obj isKindOfClass:NSArray.class]){for(id value in obj)matchingRows(value,wanted,output);return;}
 if(![obj isKindOfClass:NSDictionary.class])return;
 NSString *ident=scalar(obj[@"id"] ?: obj[@"blockID"]);
 if(ident.length && [wanted containsObject:ident.lowercaseString]){
   NSMutableDictionary *row=[@{@"id":ident} mutableCopy];
   for(NSString *key in @[@"body",@"replacement",@"location",@"length",@"kind",@"isCompleted"])if(obj[key])row[key]=obj[key];[output addObject:row];}
 for(id value in [obj allValues])if([value isKindOfClass:NSArray.class]||[value isKindOfClass:NSDictionary.class])matchingRows(value,wanted,output);
}
static void diskRows(NSString *phase,NSString *first,NSString *second){
 NSMutableSet *wanted=[NSMutableSet new];for(NSString *idn in @[first?:@"",second?:@"",controlEditorID?:@""]){if([idn hasPrefix:@"task-board-editor-"])[wanted addObject:[[idn substringFromIndex:@"task-board-editor-".length] lowercaseString]];}
 NSURL *support=[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask]firstObject];NSMutableArray *files=[NSMutableArray new];
 for(NSString *sub in @[@"Nearpane Alpha Profiles",@"Nearpane"]){
    NSURL *base=[support URLByAppendingPathComponent:sub];NSDirectoryEnumerator *en=[NSFileManager.defaultManager enumeratorAtURL:base includingPropertiesForKeys:@[NSURLIsSymbolicLinkKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
    for(NSURL *path in en){NSNumber *sym;[path getResourceValue:&sym forKey:NSURLIsSymbolicLinkKey error:nil];if(sym.boolValue){[en skipDescendants];continue;}
      NSString *name=path.lastPathComponent;if(![name isEqual:@"sidebar-notebook.json"]&&![name isEqual:@"sidebar-notebook.journal-v2.jsonl"])continue;
      NSData *data=[NSData dataWithContentsOfURL:path];if(!data||data.length>8*1024*1024)continue;NSMutableArray *matches=[NSMutableArray new];
      if([name hasSuffix:@".jsonl"]){NSString *content=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];for(NSString *line in [content componentsSeparatedByString:@"\n"]){if(!line.length)continue;NSData *one=[line dataUsingEncoding:NSUTF8StringEncoding];id obj=[NSJSONSerialization JSONObjectWithData:one options:0 error:nil];if(obj)matchingRows(obj,wanted,matches);}}
      else {id doc=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];if(doc)matchingRows(doc,wanted,matches);}
      [files addObject:@{@"file":name,@"matches":matches,@"bytes":@(data.length)}];}}
 logEvent(@"diskTaskRows",@{@"phase":phase,@"wantedUUIDs":wanted.allObjects,@"snapshotAndJournal":files});
}
static int block(NSString *reason){logEvent(@"blocked",@{@"reason":reason});return 77;}
int main(void){@autoreleasepool{
 out=NSProcessInfo.processInfo.environment[@"OUT"];bundlePath=NSProcessInfo.processInfo.environment[@"APP"];
 NSString *lp=[out stringByAppendingPathComponent:@"release-task-filter.jsonl"];[NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
 run(@"/usr/bin/open",@[bundlePath]);waitMS(800);if(!relink()||!AXIsProcessTrusted()||!CGPreflightPostEventAccess())return block(@"no candidate or real input access");
 compact();if(!dismissGuidance(@"initial"))return block(@"first-run permission guidance still overlays the main window");enterTasks();
 if(!dismissGuidance(@"before-user-input"))return block(@"guidance returned before interaction");
 snap(@"00-guide-absent-in-task-warehouse",YES);
 if(!clearQuery())return block(@"could not prepare unfiltered task list");
 NSArray *initial=ids();if(!pointerAdd())return block(@"cannot route physical click to unfiltered add");
 NSArray *delta=diff(ids(),initial);if(delta.count!=1)return block(@"baseline creation produced no single observable UUID");NSString *editor=delta[0];NSString *marker=[NSString stringWithFormat:@"A8-FILTER-%u",(unsigned)getpid()];
 if(!focusField(editor))return block(@"new task editor did not take focus");input(marker);if(![fieldVal(editor) isEqual:marker])return block(@"new task did not read back");
 if(!focusField(@"tasks-search"))return block(@"search field did not take focus");input(marker);if(![fieldVal(@"tasks-search") isEqual:marker])return block(@"cannot set task query");
 NSArray *prior=ids();snap(@"01-filter-before-add",YES);if(!pointerAdd())return block(@"cannot route physical click to filtered add");
 NSArray *after=ids();snap(@"02-filter-after-add",YES);if(!clearQuery())return block(@"cannot clear task query");NSArray *all=ids();NSArray *created=diff(all,[initial arrayByAddingObject:editor]);
 NSString *blankID=created.count==1?created.firstObject:@"";NSString *blankText=blankID.length?fieldVal(blankID):@"";
 logEvent(@"filteredCreate",@{@"unfilteredInitial":initial,@"knownEditor":editor,@"query":marker,@"visibleBefore":prior,@"visibleAfterClick":after,@"visibleAfterClearing":all,@"newUUIDs":created,@"newText":blankText});
 if(focusField(@"tasks-search")){input(marker);if([fieldVal(@"tasks-search") isEqual:marker]&&focusField(editor)){keyCode(0,kCGEventFlagMaskCommand);NSMutableArray *trace=[NSMutableArray new];
  NSArray *letters=@[@"z",@"e",@"d"];int codes[]={6,14,2};
  for(int step=0;step<3;step++){if(!owned())break;NSString *ch=letters[step];keyCode(codes[step],0);waitMS(265);id focused=attr(root,@"AXFocusedUIElement");AXUIElementRef f=focused?(__bridge AXUIElementRef)focused:NULL;
    [trace addObject:@{@"key":ch,@"visibleEditors":ids(),@"focusID":f?scalar(attr(f,@"AXIdentifier")):@"",@"focusRole":f?scalar(attr(f,@"AXRole")):@"",@"query":fieldVal(@"tasks-search")}];}
  BOOL cleared=clearQuery();logEvent(@"filteredRewrite",@{@"editor":editor,@"intended":@"zed",@"trace":trace,@"unfiltered":@(cleared),@"body":fieldVal(editor)});}}
 if(!dismissGuidance(@"before-control")||!clearQuery())return block(@"no clean unfiltered control");
 NSArray *preControl=ids();if(!pointerAdd())return block(@"unfiltered positive control add was not reachable");
 NSArray *controlDelta=diff(ids(),preControl);if(controlDelta.count!=1)return block(@"unfiltered control did not produce one UUID");
 controlEditorID=controlDelta[0];if(!focusField(controlEditorID))return block(@"unfiltered control editor did not take physical pointer focus");
 NSMutableArray *steps=[NSMutableArray new];for(NSNumber *code in @[@6,@14,@2]){if(!owned())return block(@"left candidate during positive control");keyCode(code.intValue,0);waitMS(265);[steps addObject:fieldVal(controlEditorID)];}
 logEvent(@"unfilteredPositiveControl",@{@"editor":controlEditorID,@"expected":@"zed",@"afterEachKey":steps,@"matched":@([steps.lastObject isEqual:@"zed"])});
 snap(@"03-before-restart",YES);pid_t former=app.processIdentifier;waitMS(500);
 diskRows(@"beforeQuit",editor,blankID);
 if(!quitThroughProductMenu()){diskRows(@"quitUnverified",editor,blankID);return block(@"product quit menu did not have verified BSD PID removal");}
 diskRows(@"afterVerifiedExit",editor,blankID);
 run(@"/usr/bin/open",@[bundlePath]);waitMS(750);if(!relink()||app.processIdentifier==former)return block(@"fresh host not observed");enterTasks();if(!dismissGuidance(@"after-relaunch")||!clearQuery())return block(@"could not verify restored window without guidance");NSArray *afterRestart=ids();
 logEvent(@"persistedRows",@{@"oldPID":@(former),@"newPID":@(app.processIdentifier),@"visibleIDs":afterRestart,@"filteredNewSurvives":@(blankID.length&&[afterRestart containsObject:blankID]),@"bodyAfterRestart":fieldVal(editor),@"unfilteredControlBodyAfterRestart":fieldVal(controlEditorID)});
 diskRows(@"afterReopen",editor,blankID);snap(@"04-after-restart",YES);CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$temp/task.m" -o "$temp/task"
"$temp/task"
