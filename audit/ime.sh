#!/bin/bash
# Exercise Apple's native Simplified Pinyin using actual HID key codes in an isolated GUI runner.
set -eu
: "${APP:?}" "${OUT:?}"
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true ]]
dir=$(cd "$(dirname "$0")" && pwd -P); mkdir -p "$OUT"
APP=$(cd "$APP" && pwd -P); OUT=$(cd "$OUT" && pwd -P); export APP OUT
temp=$(mktemp -d); trap 'rm -rf "$temp"' EXIT
python3 - "$dir/ui.sh" "$temp/core.m" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().split("<<'OBJC'\n",1)[1].split("\nOBJC\n",1)[0];Path(sys.argv[2]).write_text(s)
PY
cp "$dir/ime-textedit.h" "$dir/native-quit.h" "$temp/"
cat > "$temp/ime.m" <<'OBJC'
#import <Carbon/Carbon.h>
#define main native_first_main
#include "core.m"
#undef main
#include "native-quit.h"
static NSString * const editorID=@"notebook-editor-document";
static int ace=0, skipped=0;
static TISInputSourceRef chosen;
static id tisValue(TISInputSourceRef source,CFStringRef key){return source?(__bridge id)TISGetInputSourceProperty(source,key):nil;}
static NSString *imeID(TISInputSourceRef source){return scalar(tisValue(source,kTISPropertyInputSourceID));}
static NSString *currentIME(void){TISInputSourceRef current=TISCopyCurrentKeyboardInputSource();NSString *s=imeID(current);if(current)CFRelease(current);return s;}
static TISInputSourceRef lookupSource(NSString *ident,BOOL allInstalled){
 NSDictionary *f=@{(__bridge NSString *)kTISPropertyInputSourceID:ident};
 NSArray *sources=CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)f,allInstalled));
 for(id box in sources){TISInputSourceRef source=(__bridge TISInputSourceRef)box;if([imeID(source) isEqual:ident]){CFRetain(source);return source;}}
 return NULL;
}
static NSDictionary *describeMode(NSString *ident){
 TISInputSourceRef all=lookupSource(ident,YES),live=lookupSource(ident,NO);
 NSDictionary *result=@{@"id":ident,@"installed":@(all!=NULL),@"listedEnabled":@(live!=NULL),
   @"enabled":tisValue(all,kTISPropertyInputSourceIsEnabled)?:@NO,@"enableCapable":tisValue(all,kTISPropertyInputSourceIsEnableCapable)?:@NO,
   @"selectCapable":tisValue(all,kTISPropertyInputSourceIsSelectCapable)?:@NO};
 if(all)CFRelease(all);if(live)CFRelease(live);return result;
}
static NSArray *ownedMenuNodes(id start,NSString *desired){
 NSMutableArray *found=[NSMutableArray new],*queue=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
 if(start)[queue addObject:start];
 for(NSUInteger i=0;i<queue.count&&i<360;i++){id e=queue[i];if([seen containsObject:e])continue;[seen addObject:e];
    AXUIElementRef el=(__bridge AXUIElementRef)e;if([scalar(attr(el,@"AXRole")) isEqual:desired])[found addObject:e];
    id kids=attr(el,@"AXChildren");if([kids isKindOfClass:NSArray.class])[queue addObjectsFromArray:kids];
 }
 return found;
}
static BOOL chooseInputMenu(void){
 NSArray *agents=@[@"com.apple.TextInputMenuAgent",@"com.apple.controlcenter",@"com.apple.systemuiserver"];
 for(NSString *bid in agents)for(NSRunningApplication *owner in [NSRunningApplication runningApplicationsWithBundleIdentifier:bid]){
   if(owner.terminated)continue;
   AXUIElementRef ax=AXUIElementCreateApplication(owner.processIdentifier);AXUIElementSetMessagingTimeout(ax,0.6);
   NSMutableArray *bars=[NSMutableArray new];for(NSString *key in @[@"AXExtrasMenuBar",@"AXMenuBar"]){id b=attr(ax,key);if(b)[bars addObject:b];}
   for(id bar in bars){
     NSArray *items=ownedMenuNodes(bar,@"AXMenuBarItem");NSMutableArray *available=[NSMutableArray new];
     for(id box in items){AXUIElementRef x=(__bridge AXUIElementRef)box;NSString *ident=scalar(attr(x,@"AXIdentifier")), *title=scalar(attr(x,@"AXTitle")), *desc=scalar(attr(x,@"AXDescription"));
       NSString *token=[[NSString stringWithFormat:@"%@ %@ %@",ident,title,desc] lowercaseString];[available addObject:token];
       BOOL exactOwner=[bid caseInsensitiveCompare:@"com.apple.TextInputMenuAgent"]==NSOrderedSame && items.count==1;
       BOOL known=NO;for(NSString *m in @[@"input menu",@"input source",@"inputmenu",@"menuextra.textinput",@"textinputmenu",@"输入法",@"输入菜单"])if([token containsString:m])known=YES;
       if(!known&&!exactOwner)continue;
       AXError pressRC=AXUIElementPerformAction(x,kAXPressAction);waitMS(400);
       NSMutableArray *names=[NSMutableArray new];BOOL selected=NO;
       for(id row in ownedMenuNodes(box,@"AXMenuItem")){
          AXUIElementRef menu=(__bridge AXUIElementRef)row;NSString *name=scalar(attr(menu,@"AXTitle"));
          [names addObject:name];NSString *low=name.lowercaseString;
          BOOL matches=([low containsString:@"pinyin"] && [low containsString:@"simplified"])||[name isEqual:@"简体拼音"]||[name containsString:@"拼音 - 简体"];
          if(matches){AXError rc=AXUIElementPerformAction(menu,kAXPressAction);waitMS(550);
            selected=[currentIME() isEqual:@"com.apple.inputmethod.SCIM.ITABC"];
            logEvent(@"systemInputMenuSelection",@{@"selectedLabel":name,@"ax":@(rc),@"current":currentIME()});break;}
       }
       logEvent(@"systemInputMenu",@{@"owner":bid,@"status":@(pressRC),@"labels":names,@"inputItem":token,@"selected":@(selected)});
       if(selected){CFRelease(ax);return YES;}
       id menu=attr(x,@"AXChildren");if([menu isKindOfClass:NSArray.class])for(id node in menu){
          if([scalar(attr((__bridge AXUIElementRef)node,@"AXRole")) isEqual:@"AXMenu"])AXUIElementPerformAction((__bridge AXUIElementRef)node,CFSTR("AXCancel"));}
     }
     if(available.count)logEvent(@"systemInputMenuInventory",@{@"agent":bid,@"items":available});
   }
   CFRelease(ax);
 }
 return NO;
}
static NSArray *candidateWindows(void){
    NSArray *all=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
    NSMutableArray *rows=[NSMutableArray new];
    for(NSDictionary *w in all){pid_t pid=[w[(__bridge NSString *)kCGWindowOwnerPID] intValue];
      NSRunningApplication *ap=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
      NSString *name=scalar(w[(__bridge NSString *)kCGWindowOwnerName]), *bid=ap.bundleIdentifier ?: @"";
      NSString *combined=[NSString stringWithFormat:@"%@ %@",bid,name];
      NSString *low=combined.lowercaseString;
      BOOL relevant=NO;for(NSString *term in @[@"inputmethod",@"input method",@"imk",@"pinyin",@"scim",@"keyboardim",@"textinput",@"输入法",@"拼音"])
         if([low containsString:term]){relevant=YES;break;}
      if(relevant)[rows addObject:@{@"id":w[(__bridge NSString *)kCGWindowNumber] ?: @0,@"bundle":bid,@"owner":name,
        @"bounds":w[(__bridge NSString *)kCGWindowBounds] ?: @{},@"layer":w[(__bridge NSString *)kCGWindowLayer] ?: @0}];
    }return rows;
}
static NSString *fullText(void){
    inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[editorID];id v=f?attr(f,@"AXValue"):nil;return [v isKindOfClass:NSString.class]?v:@"";
}
static NSString *tail(NSString *s){return s.length>90?[s substringFromIndex:s.length-90]:s;}
static NSString *suffixFrom(NSString *before,NSString *after){return [after hasPrefix:before]?[after substringFromIndex:before.length]:[NSString stringWithFormat:@"<prefix changed> %@",tail(after)];}
static BOOL front(void){return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==app.processIdentifier;}
static BOOL physical(NSString *idn){
    inventory();AXUIElementRef el=(__bridge AXUIElementRef)elements[idn];if(!el)return NO;
    id p=attr(el,@"AXPosition"),s=attr(el,@"AXSize");CGPoint o;CGSize z;
    if(!p||!s||CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID()||CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID()||
      !AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&o)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&z))return NO;
    CGPoint c=CGPointMake(o.x+z.width/2,o.y+z.height/2);AXUIElementRef d=AXUIElementCreateSystemWide(),hit=NULL;
    AXError ec=AXUIElementCopyElementAtPosition(d,c.x,c.y,&hit);CFRelease(d);
    if(ec!=kAXErrorSuccess||!hit)return NO;
    id b=CFBridgingRelease(hit);pid_t pid=0;AXUIElementGetPid((__bridge AXUIElementRef)b,&pid);if(pid!=app.processIdentifier)return NO;
    BOOL confirmed=NO;for(int depth=0;b&&depth<12;depth++){AXUIElementRef n=(__bridge AXUIElementRef)b;if(CFEqual(n,el)||[scalar(attr(n,@"AXIdentifier")) isEqual:idn]){confirmed=YES;break;}b=attr(n,@"AXParent");}
    if(!confirmed)return NO;
    CGEventType kinds[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
    for(int i=0;i<3;i++){CGEventRef e=CGEventCreateMouseEvent(NULL,kinds[i],c,kCGMouseButtonLeft);if(!e)return NO;
      if(i>0)CGEventSetIntegerValueField(e,kCGMouseEventClickState,1);CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(40);}
    waitMS(380);logEvent(@"realPointer",@{@"id":idn,@"point":@[@(c.x),@(c.y)]});return YES;
}
static BOOL keyDownUp(int code){
    if(!front()||![currentIME() isEqual:imeID(chosen)])return NO;
    CGEventFlags flags=CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    if(flags & (kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift)){
        logEvent(@"keyBlockedByModifier",@{@"key":@(code),@"sessionFlags":@(flags)});
        return NO;
    }
    for(int i=0;i<2;i++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,i==0);if(!e)return NO;CGEventSetFlags(e,0);CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(50);}
    return YES;
}
static BOOL focusEditor(void){
    inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[editorID];if(!f)return NO;
    AXUIElementSetAttributeValue(f,kAXFocusedAttribute,kCFBooleanTrue);waitMS(120);
    id text=attr(f,@"AXValue");if(![text isKindOfClass:NSString.class])return NO;
    CFRange range=CFRangeMake([text length],0);AXValueRef ax=AXValueCreate(kAXValueCFRangeType,&range);
    AXUIElementSetAttributeValue(f,kAXSelectedTextRangeAttribute,ax);CFRelease(ax);waitMS(90);
    return front()&&[attr(f,@"AXFocused") boolValue];
}
static NSString *markerRange(void){
    inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[editorID];
    id a=f?attr(f,@"AXMarkedTextRange"):nil;CFRange r;
    if(a && CFGetTypeID((__bridge CFTypeRef)a)==AXValueGetTypeID() && AXValueGetValue((__bridge AXValueRef)a,kAXValueCFRangeType,&r))
      return [NSString stringWithFormat:@"%ld+%ld",(long)r.location,(long)r.length];
    return @"unavailable";
}
static void go(NSString *idn){if(!physical(idn))press(idn);}
static void recordCompositionWindows(NSString *name, NSString *phase) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableArray *stack = [NSMutableArray array];
    for (NSDictionary *window in windows) {
        [stack addObject:@{@"window":window[(__bridge NSString *)kCGWindowNumber] ?: @0,
                           @"pid":window[(__bridge NSString *)kCGWindowOwnerPID] ?: @0,
                           @"owner":window[(__bridge NSString *)kCGWindowOwnerName] ?: @"",
                           @"layer":window[(__bridge NSString *)kCGWindowLayer] ?: @0,
                           @"bounds":window[(__bridge NSString *)kCGWindowBounds] ?: @{},
                           @"alpha":window[(__bridge NSString *)kCGWindowAlpha] ?: @0}];
    }
    logEvent(@"desktopWindowStack", @{@"screenshot":name, @"phase":phase, @"frontToBack":stack});
}
static void shot(NSString *name) {
    recordCompositionWindows(name, @"before");
    run(@"/usr/sbin/screencapture", @[@"-x", @"-t", @"png",
        [out stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]]);
    recordCompositionWindows(name, @"after");
}
static void trial(NSString *route,NSUInteger index){
    go(@"main-nav-library");go(@"settings-nav-memoArchive");
    if([route isEqual:@"same-window-search"]){inventory();if(!elements[@"notebook-search"])go(@"notebook-show-search");}
    if(!focusEditor()){logEvent(@"trialBlocked",@{@"route":route,@"reason":@"editor not focused and frontmost"});skipped++;return;}
    // This separator is fixture setup. The composition itself receives only n i h a o, then the stated terminating gesture.
    NSString *separator=[NSString stringWithFormat:@" A8-%lu。",(unsigned long)index];
    inventory();AXUIElementRef seedEditor=(__bridge AXUIElementRef)elements[editorID];AXError seedStatus=kAXErrorNoValue;
    if(seedEditor)seedStatus=AXUIElementSetAttributeValue(seedEditor,kAXSelectedTextAttribute,(__bridge CFStringRef)separator);
    waitMS(180);NSString *before=fullText();logEvent(@"fixturePrefix",@{@"route":route,@"ax":@(seedStatus),@"separatorObserved":@([before hasSuffix:separator]),@"beforeLength":@(before.length)});
    if(![currentIME() isEqual:imeID(chosen)]){OSStatus rc=TISSelectInputSource(chosen);waitMS(400);logEvent(@"reselect",@{@"rc":@(rc),@"actual":currentIME()});}
    if(!focusEditor()||![currentIME() isEqual:imeID(chosen)]){skipped++;logEvent(@"trialBlocked",@{@"route":route,@"reason":@"input source/focus not verified"});return;}
    NSArray *ws0=candidateWindows();
    int codes[]={45,34,4,0,31};for(int j=0;j<5;j++){if(!keyDownUp(codes[j])){logEvent(@"trialBlocked",@{@"route":route,@"reason":@"lost source/focus before completing HID sequence"});skipped++;return;}}
    waitMS(500);NSString *marked=fullText();NSArray *ws=candidateWindows();NSString *mr=markerRange();NSString *tag=[NSString stringWithFormat:@"%02lu-%@",(unsigned long)index,route];
    shot([tag stringByAppendingString:@"-before-commit"]);BOOL acted=NO;
    if([route isEqual:@"space"])acted=keyDownUp(49);
    else if([route isEqual:@"escape"])acted=keyDownUp(53);
    else if([route isEqual:@"same-window-search"]){
       inventory();
       NSString *entry=elements[@"notebook-search"]?@"notebook-search":(elements[@"notebook-resume-search"]?@"notebook-resume-search":@"notebook-show-search");
       BOOL clicked=physical(entry);inventory();
       for(int sample=0;sample<5;sample++){
           if(sample)waitMS(350);inventory();
           id focus=attr(root,@"AXFocusedUIElement");NSString *owner=focus?scalar(attr((__bridge AXUIElementRef)focus,@"AXIdentifier")):@"";
           logEvent(@"resumeObservation",@{@"index":@(index),@"sample":@(sample),@"entry":entry,@"focus":owner,@"front":@(front()),@"editable":@(elements[@"notebook-search"]!=nil),@"resume":@(elements[@"notebook-resume-search"]!=nil),@"suffix":suffixFrom(before,fullText())});
       }
       shot([tag stringByAppendingString:@"-first-click"]);
       if(!elements[@"notebook-search"] && elements[@"notebook-resume-search"]){
           BOOL retried=physical(@"notebook-resume-search");waitMS(500);inventory();
           logEvent(@"resumeRetry",@{@"sent":@(retried),@"editable":@(elements[@"notebook-search"]!=nil)});
       }
       if(clicked && ![entry isEqual:@"notebook-search"] && elements[@"notebook-search"]){
           clicked=physical(@"notebook-search");inventory();
       }
       AXUIElementRef search=(__bridge AXUIElementRef)elements[@"notebook-search"];id focused=attr(root,@"AXFocusedUIElement");
       NSString *fid=focused?scalar(attr((__bridge AXUIElementRef)focused,@"AXIdentifier")):@"";
       BOOL inSearch=search&&([attr(search,@"AXFocused") boolValue]||[fid isEqual:@"notebook-search"]);
       BOOL editorStayed=elements[editorID]!=nil;NSString *atBlur=fullText();
       BOOL returned=clicked&&inSearch&&editorStayed&&physical(editorID);acted=returned;
       logEvent(@"sameViewBlur",@{@"searchClick":@(clicked),@"searchFocused":@(inSearch),@"focusID":fid,@"editorRemainedMounted":@(editorStayed),@"duringBlurSuffix":suffixFrom(before,atBlur),@"clickedBackIntoEditor":@(returned)});
    }else {
      // A direct element press would skip hit testing. Only a verified click qualifies for the composition-switch observation.
      acted=physical(@"settings-nav-tasksArchive");inventory();BOOL left=elements[@"tasks-search"]!=nil && elements[editorID]==nil;
      logEvent(@"navigation",@{@"naturalClick":@(acted),@"taskArchiveAndNoNotebook":@(left)});acted=acted&&left;
      if(acted){BOOL back=physical(@"settings-nav-memoArchive");inventory();acted=back&&elements[editorID]!=nil;}
    }
    waitMS(450);NSString *after=fullText();NSString *delta=suffixFrom(before,after);shot([tag stringByAppendingString:@"-result"]);
    if(acted&&[route isEqual:@"space"]&&[delta rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0x4e00,0x5200)]].location!=NSNotFound)ace++;
    logEvent(@"trial",@{@"route":route,@"index":@(index),@"source":currentIME(),@"issuedFinalActionAndVerifiedNavigationWhenApplicable":@(acted),@"controlHanCommitsSoFar":@(ace),
      @"physicalLetterSequence":@"nihao",@"beforeTail":tail(before),@"duringSuffix":suffixFrom(before,marked),@"afterSuffix":delta,
      @"AXMarkedTextRangeBeforeFinal":mr,@"preExistingIMEWindows":ws0,@"IMEWindowsDuring":ws,@"IMEWindowsAfter":candidateWindows()});
}
#include "ime-textedit.h"
static void collectIMEText(id value,NSMutableArray *items){
 if([value isKindOfClass:NSArray.class]){for(id v in value)collectIMEText(v,items);return;}
 if(![value isKindOfClass:NSDictionary.class])return;
 // Preserve synthetic task identity even when an abandoned draft has no searchable text.
 if([value[@"kind"] isEqual:@"task"] && [value[@"id"] isKindOfClass:NSString.class]){
    id body=value[@"body"];
    [items addObject:@{@"field":@"taskInventory",@"id":value[@"id"],@"bodyLength":@([body isKindOfClass:NSString.class]?(NSInteger)[body length]:-1)}];
 }
 for(NSString *k in @[@"body",@"replacement"]){id txt=value[k];if([txt isKindOfClass:NSString.class]&&([txt containsString:@"A8-"]||[txt containsString:@"ni hao"]||[txt containsString:@"你好"]))
     [items addObject:@{@"field":k,@"text":tail(txt),@"id":scalar(value[@"id"] ?: value[@"blockID"])}];}
 for(id v in [value allValues])if([v isKindOfClass:NSDictionary.class]||[v isKindOfClass:NSArray.class])collectIMEText(v,items);
}
static void diskIME(NSString *phase){
 NSURL *support=[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask]firstObject];NSMutableArray *files=[NSMutableArray new];
 for(NSString *sub in @[@"Nearpane Alpha Profiles",@"Nearpane"]){NSURL *base=[support URLByAppendingPathComponent:sub];NSDirectoryEnumerator *e=[NSFileManager.defaultManager enumeratorAtURL:base includingPropertiesForKeys:@[NSURLIsSymbolicLinkKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
   for(NSURL *p in e){NSNumber *sym;[p getResourceValue:&sym forKey:NSURLIsSymbolicLinkKey error:nil];if(sym.boolValue){[e skipDescendants];continue;}
    NSString *name=p.lastPathComponent;if(![name isEqual:@"sidebar-notebook.json"]&&![name isEqual:@"sidebar-notebook.journal-v2.jsonl"])continue;
    NSData *d=[NSData dataWithContentsOfURL:p];if(!d.length||d.length>8*1024*1024)continue;NSMutableArray *a=[NSMutableArray new];
    if([name hasSuffix:@".jsonl"]){NSString *t=[[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding];for(NSString *line in [t componentsSeparatedByString:@"\n"]){if(line.length)collectIMEText([NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil],a);}}
    else collectIMEText([NSJSONSerialization JSONObjectWithData:d options:0 error:nil],a);
    [files addObject:@{@"file":name,@"fixtureValues":a}];}}
 logEvent(@"notebookDiskComposition",@{@"phase":phase,@"files":files});
}
static void verifyReopen(NSString *expected,NSString *path){
 run(@"/usr/bin/open",@[path]);waitMS(650);pid_t old=app.processIdentifier;inventory();BOOL liveEditor=elements[editorID]!=nil;NSString *atExit=liveEditor?fullText():nil;
 logEvent(@"immediatePreQuit",@{@"editorAvailable":@(liveEditor),@"length":@(atExit.length),@"tail":tail(atExit?:@""),@"matchesLastTrial":@([expected isEqual:atExit])});diskIME(@"beforeQuit");
 if(!quitThroughProductMenu()){logEvent(@"reopenNotVerified",@{@"pid":@(old),@"detail":@"product menu exit unavailable or BSD PID still present"});return;}
 diskIME(@"verifiedExit");run(@"/usr/bin/open",@[path]);BOOL linked=NO;
 for(int n=0;n<35&&!linked;n++){for(NSRunningApplication *candidate in NSWorkspace.sharedWorkspace.runningApplications)
    if([[candidate.bundleURL.path stringByResolvingSymlinksInPath] isEqual:path]&&candidate.processIdentifier!=old&&pidExists(candidate.processIdentifier)){
      CFRelease(root);app=candidate;root=AXUIElementCreateApplication(candidate.processIdentifier);AXUIElementSetMessagingTimeout(root,1);linked=YES;break;}
    if(!linked)[[NSRunLoop currentRunLoop]runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];}
 if(!linked){logEvent(@"reopenNotVerified",@{@"detail":@"fresh candidate PID not found"});return;}
 waitMS(800);go(@"product-permission-guidance-close");go(@"main-nav-library");go(@"settings-nav-memoArchive");NSString *nowText=fullText();
 logEvent(@"reopenedComposition",@{@"previousPID":@(old),@"newPID":@(app.processIdentifier),@"wholeTextEqualsBeforeQuit":@(liveEditor && [atExit isEqual:nowText]),@"wholeTextEqualsLastTrial":@([expected isEqual:nowText]),@"beforeLength":@(atExit.length),@"afterLength":@(nowText.length),@"afterTail":tail(nowText)});
 diskIME(@"afterReopen");shot(@"08-fresh-candidate-notebook");
}
static BOOL toggleViaMenu(NSString *name) {
    pid_t old=app.processIdentifier;BOOL dispatched=NO;
    for(NSString *attribute in @[@"AXExtrasMenuBar",@"AXMenuBar"]){
        id bar=attr(root,attribute);if(!bar)continue;id owner=nil;
        for(id b in quitChildren(bar,1)){AXUIElementRef x=(__bridge AXUIElementRef)b;
          if([scalar(attr(x,@"AXTitle")) isEqual:@"Nearpane"]||[scalar(attr(x,@"AXDescription")) isEqual:@"Nearpane"]){owner=b;break;}}
        if(!owner)continue;AXUIElementRef item=(__bridge AXUIElementRef)owner;
        BOOL buttonMouse=physicalMenuAction(item,@"Nearpane",@"");
        AXError opening=buttonMouse?kAXErrorSuccess:kAXErrorFailure;waitMS(360);
        NSMutableArray *candidates=[NSMutableArray new];id found=nil;
        for(id b in quitChildren(owner,4)){AXUIElementRef x=(__bridge AXUIElementRef)b;
          NSString *idn=scalar(attr(x,@"AXIdentifier")),*title=scalar(attr(x,@"AXTitle"));
          if([scalar(attr(x,@"AXRole")) isEqual:@"AXMenuItem"]){[candidates addObject:@[idn,title]];
              if([title isEqual:@"侧栏最小化"]&&[idn isEqual:@"toggleSurface"]){found=b;break;}}}
        logEvent(@"toggleMenu",@{@"origin":attribute,@"openViaMouse":@(buttonMouse),@"openStatus":@(opening),@"items":candidates,@"identified":@(found!=nil)});
        if(!found)continue;
        run(@"/usr/sbin/screencapture",@[@"-x",@"-t",@"png",[out stringByAppendingPathComponent:[name stringByAppendingString:@"-menu.png"]]]);
        AXUIElementRef quitItem=(__bridge AXUIElementRef)found;NSString *idn=scalar(attr(quitItem,@"AXIdentifier"));
        BOOL mouse=physicalMenuAction(quitItem,@"侧栏最小化",idn);AXError sent=mouse?kAXErrorSuccess:kAXErrorFailure;
        dispatched=mouse||sent==kAXErrorSuccess||sent==kAXErrorFailure||sent==kAXErrorCannotComplete;
        logEvent(@"toggleInvoked",@{@"origin":attribute,@"mouse":@(mouse),@"status":@(sent),@"oldPID":@(old)});
        return mouse;
    }
    return NO;
}
static BOOL expandTiny(void) {
    for(NSDictionary *w in winList()){
        NSDictionary *b=w[@"bounds"];CGFloat width=[b[@"Width"] doubleValue],height=[b[@"Height"] doubleValue];
        if(width<4||width>90||height<15||height>330||[w[@"layer"] intValue]<1)continue;
        CGPoint p=CGPointMake([b[@"X"] doubleValue]+width/2,[b[@"Y"] doubleValue]+height/2);
        AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;
        AXError err=AXUIElementCopyElementAtPosition(sys,p.x,p.y,&hit);CFRelease(sys);
        if(err||!hit)continue;
        pid_t owner=0;AXUIElementGetPid(hit,&owner);
        logEvent(@"tiny-hit",@{@"window":w,@"point":@[@(p.x),@(p.y)],@"owner":@(owner),@"pid":@(app.processIdentifier),@"id":scalar(attr(hit,@"AXIdentifier")),@"role":scalar(attr(hit,@"AXRole"))});CFRelease(hit);
        if(owner!=app.processIdentifier)continue;
        CGEventType seq[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
        for(int j=0;j<3;++j){CGEventRef ev=CGEventCreateMouseEvent(NULL,seq[j],p,kCGMouseButtonLeft);if(!ev)return NO;
            if(j)CGEventSetIntegerValueField(ev,kCGMouseEventClickState,1);
            CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);waitMS(65);}
        return YES;
    }return NO;
}
static void testBelow(NSString *tag){
    if(!getenv("HIT_LOG"))return;
    waitMS(750);snap([tag stringByAppendingString:@"-below"],YES);
    for(NSNumber *num in @[@308,@243,@250,@308]){
        CGPoint p=CGPointMake(CGDisplayPixelsWide(CGMainDisplayID())-120,num.doubleValue);
        if(CGDisplayPixelsWide(CGMainDisplayID())!=1024)break;
        AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;
        AXUIElementCopyElementAtPosition(sys,p.x,p.y,&hit);CFRelease(sys);
        if(!hit)continue;
        pid_t owner=0;AXUIElementGetPid(hit,&owner);
        NSString *ident=scalar(attr(hit,@"AXIdentifier")),*role=scalar(attr(hit,@"AXRole"));CFRelease(hit);
        BOOL ok=owner==app.processIdentifier || owner==atoi(getenv("HIT_PID"));
        logEvent(@"below-hit",@{@"tag":tag,@"point":@[@(p.x),@(p.y)],@"owner":@(owner),@"host":@(app.processIdentifier),@"target":@(atoi(getenv("HIT_PID"))),@"id":ident,@"role":role,@"posting":@(ok),@"wins":winList()});
        if(!ok)continue;
        CGEventType seq[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
        for(int j=0;j<3;++j){CGEventRef ev=CGEventCreateMouseEvent(NULL,seq[j],p,kCGMouseButtonLeft);if(!ev)break;
            if(j)CGEventSetIntegerValueField(ev,kCGMouseEventClickState,1);
            CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);waitMS(60);}
        waitMS(220);
    }
}
int main(void){@autoreleasepool{
 out=NSProcessInfo.processInfo.environment[@"OUT"];NSString *path=NSProcessInfo.processInfo.environment[@"APP"];NSString *lp=[out stringByAppendingPathComponent:@"ime-events.jsonl"];
 [NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
 for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications)if([[p.bundleURL.path stringByResolvingSymlinksInPath] isEqual:path]){app=p;break;}
 if(!app||!AXIsProcessTrusted()||!CGPreflightPostEventAccess()){logEvent(@"blocked",@{@"reason":@"missing candidate or automation permission"});return 77;}
 root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1.0);
 run(@"/usr/bin/open",@[path]);waitMS(1000);go(@"product-permission-guidance-close");go(@"main-nav-modules");
 NSString *tasksID=@"module-enabled-com.holdsnow.nearpane.tasks";inventory();AXUIElementRef sw=(__bridge AXUIElementRef)elements[tasksID];
 if(sw&&[scalar(attr(sw,@"AXValue")) isEqual:@"0"])go(tasksID);
 go(@"main-nav-library");go(@"settings-nav-memoArchive");
 if(getenv("NP_MENU_MINI")){
    if(![NSProcessInfo.processInfo.environment[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"])return 77;
    physical(@"nearpane-domain-com.holdsnow.nearpane.memo");waitMS(650);
    snap(@"01-start",YES);testBelow(@"01");
    for(int i=0;i<2;i++){
        NSString *tag=[NSString stringWithFormat:@"%d",i+2];
        if(!toggleViaMenu(tag)){snap(@"blocked-menu",YES);return 78;}
        waitMS(520);snap([tag stringByAppendingString:@"-folded"],YES);
        waitMS(1300);snap([tag stringByAppendingString:@"-still"],YES);
        if(!expandTiny()){snap(@"blocked-strip",YES);return 79;}
        waitMS(900);snap([tag stringByAppendingString:@"-expanded"],YES);testBelow(tag);
    }
    return 0;
 }
 TISInputSourceRef original=TISCopyCurrentKeyboardInputSource();
 NSArray *sources=CFBridgingRelease(TISCreateInputSourceList(NULL,true));NSMutableArray *choices=[NSMutableArray new];
 for(id b in sources){TISInputSourceRef source=(__bridge TISInputSourceRef)b;NSString *ident=imeID(source);
   if([ident containsString:@"SCIM"]||[ident.lowercaseString containsString:@"pinyin"]){[choices addObject:@{@"id":ident,@"name":scalar(tisValue(source,kTISPropertyLocalizedName)),@"selectable":tisValue(source,kTISPropertyInputSourceIsSelectCapable)?:@NO}];}
   if([ident isEqual:@"com.apple.inputmethod.SCIM.ITABC"]&&[tisValue(source,kTISPropertyInputSourceIsSelectCapable) boolValue])chosen=source;
 }
 logEvent(@"sources",@{@"original":imeID(original),@"found":choices,@"target":imeID(chosen),@"OS":NSProcessInfo.processInfo.operatingSystemVersionString});
 if(!chosen||!original){logEvent(@"blocked",@{@"reason":@"Apple Simplified Pinyin or original source unavailable"});if(original)CFRelease(original);CFRelease(root);return 77;}
 CFRetain(chosen);
 NSString *groupID=@"com.apple.inputmethod.SCIM",*modeID=imeID(chosen);
 TISInputSourceRef parent=lookupSource(groupID,YES);
 BOOL wasEnabled=[tisValue(chosen,kTISPropertyInputSourceIsEnabled) boolValue],parentWasEnabled=[tisValue(parent,kTISPropertyInputSourceIsEnabled) boolValue];
 logEvent(@"preflightModes",@{@"parent":describeMode(groupID),@"mode":describeMode(modeID)});
 OSStatus parentEnable=parent&&!parentWasEnabled?TISEnableInputSource(parent):noErr;
 waitMS(750);
 // The initial inert object predated enabling its parent. Requery first and select the live enabled reference last.
 TISInputSourceRef fresh=lookupSource(modeID,YES);
 OSStatus e=fresh&&!wasEnabled?TISEnableInputSource(fresh):noErr;
 if(fresh)CFRelease(fresh);
 OSStatus pick=paramErr;
 for(int attempt=0;attempt<5;attempt++){
   waitMS(250+attempt*160);TISInputSourceRef enabled=lookupSource(modeID,NO);
   if(enabled){pick=TISSelectInputSource(enabled);CFRelease(enabled);waitMS(220);}
   logEvent(@"modeAttempt",@{@"attempt":@(attempt+1),@"parentEnableStatus":@(parentEnable),@"modeEnableStatus":@(e),@"selectStatus":@(pick),@"parent":describeMode(groupID),@"mode":describeMode(modeID),@"selected":currentIME()});
   if([currentIME() isEqual:modeID]){pick=noErr;break;}
 }
 if(![currentIME() isEqual:modeID]&&chooseInputMenu())pick=noErr;
 logEvent(@"select",@{@"enableStatus":@(e),@"selectStatus":@(pick),@"selected":currentIME(),@"previouslyEnabled":@(wasEnabled)});
 NSString *textBeforeQuit=nil;
 if(pick==noErr&&[currentIME() isEqual:imeID(chosen)]){
   if(!getenv("NP_TEXTEDIT_REFERENCE_ONLY")){
      trial(@"space",1);trial(@"escape",2);trial(@"switch",3);trial(@"switch",4);trial(@"space",5);
      trial(@"same-window-search",6);trial(@"same-window-search",7);textBeforeQuit=fullText();
   }
   referenceTextEdit();
 }else logEvent(@"blocked",@{@"reason":@"TIS selection not established"});
 OSStatus restore=TISSelectInputSource(original);waitMS(250);NSString *restored=currentIME();
 OSStatus disabled=(!wasEnabled&&![restored isEqual:imeID(chosen)])?TISDisableInputSource(chosen):noErr;
 OSStatus parentDisable=(parent&&!parentWasEnabled&&[restored isEqual:imeID(original)]&&![restored hasPrefix:groupID])?TISDisableInputSource(parent):noErr;
 logEvent(@"restoredSourceTree",@{@"parentDisable":@(parentDisable),@"parent":describeMode(groupID),@"mode":describeMode(modeID)});
 if(parent)CFRelease(parent);
 logEvent(@"finish",@{@"positiveHanControls":@(ace),@"skippedTrials":@(skipped),@"original":imeID(original),@"actualRestored":restored,@"restoreStatus":@(restore),@"disableStatus":@(disabled),@"interpretation":@"No Chinese space-key control or no composition evidence means no validation of system IME; Apple Pinyin only, not WeChat Pinyin."});
 if(ace>0&&textBeforeQuit.length)verifyReopen(textBeforeQuit,path);
 CFRelease(chosen);CFRelease(original);CFRelease(root);return (getenv("NP_TEXTEDIT_REFERENCE_ONLY") ? pick==noErr : ace>0) ? 0 : 77;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework Carbon -framework AppKit -framework ApplicationServices "$temp/ime.m" -o "$temp/ime"
if [[ "${NP_BELOW:-}" == 1 ]]; then
cat > "$temp/probe.m" <<'OBJC'
#import <AppKit/AppKit.h>
@interface DropTarget : NSView
@end
@implementation DropTarget
- (BOOL)acceptsFirstMouse:(NSEvent*)event {return YES;}
- (void)drawRect:(NSRect)rect {[[NSColor colorWithCalibratedRed:0.4 green:0.8 blue:0.75 alpha:1]setFill];NSRectFill(rect);
 [@"Click target" drawAtPoint:NSMakePoint(15,24) withAttributes:nil];}
- (void)mouseDown:(NSEvent*)event {
 FILE *f=fopen(getenv("HIT_LOG"),"a");if(!f)return;
 CGPoint q=NSEvent.mouseLocation;
 fprintf(f,"%.6f %.0f %.0f\n", NSProcessInfo.processInfo.systemUptime,q.x,NSMaxY(NSScreen.screens[0].frame)-q.y);
 fclose(f);
}
@end
int main(){@autoreleasepool{
 [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
 NSRect screen=NSScreen.screens[0].frame;
 NSWindow *win=[[NSWindow alloc]initWithContentRect:NSMakeRect(NSMaxX(screen)-232,NSMaxY(screen)-356,214,170) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
 win.contentView=[[DropTarget alloc]initWithFrame:NSMakeRect(0,0,214,170)];
 [win orderFrontRegardless];[NSApp run];return 0;
}}

OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit "$temp/probe.m" -o "$temp/probe"
export HIT_LOG="$OUT/mouse.txt"; touch "$HIT_LOG"
"$temp/probe" &
export HIT_PID=$!
trap 'kill "$HIT_PID" || true; rm -rf "$temp"' EXIT
fi
"$temp/ime"
