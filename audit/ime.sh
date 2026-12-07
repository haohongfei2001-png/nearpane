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
cat > "$temp/ime.m" <<'OBJC'
#import <Carbon/Carbon.h>
#define main native_first_main
#include "core.m"
#undef main
static NSString * const editorID=@"notebook-editor-document";
static int ace=0, skipped=0;
static TISInputSourceRef chosen;
static id tisValue(TISInputSourceRef source,CFStringRef key){return source?(__bridge id)TISGetInputSourceProperty(source,key):nil;}
static NSString *imeID(TISInputSourceRef source){return scalar(tisValue(source,kTISPropertyInputSourceID));}
static NSString *currentIME(void){TISInputSourceRef current=TISCopyCurrentKeyboardInputSource();NSString *s=imeID(current);if(current)CFRelease(current);return s;}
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
    for(int i=0;i<2;i++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,i==0);if(!e)return NO;CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(50);}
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
static void shot(NSString *name){run(@"/usr/sbin/screencapture",@[@"-x",@"-t",@"png",[out stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]]);}
static void trial(NSString *route,NSUInteger index){
    go(@"main-nav-library");go(@"settings-nav-memoArchive");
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
    else {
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
 TISInputSourceRef original=TISCopyCurrentKeyboardInputSource();
 NSArray *sources=CFBridgingRelease(TISCreateInputSourceList(NULL,true));NSMutableArray *choices=[NSMutableArray new];
 for(id b in sources){TISInputSourceRef source=(__bridge TISInputSourceRef)b;NSString *ident=imeID(source);
   if([ident containsString:@"SCIM"]||[ident.lowercaseString containsString:@"pinyin"]){[choices addObject:@{@"id":ident,@"name":scalar(tisValue(source,kTISPropertyLocalizedName)),@"selectable":tisValue(source,kTISPropertyInputSourceIsSelectCapable)?:@NO}];}
   if([ident isEqual:@"com.apple.inputmethod.SCIM.ITABC"]&&[tisValue(source,kTISPropertyInputSourceIsSelectCapable) boolValue])chosen=source;
 }
 logEvent(@"sources",@{@"original":imeID(original),@"found":choices,@"target":imeID(chosen),@"OS":NSProcessInfo.processInfo.operatingSystemVersionString});
 if(!chosen||!original){logEvent(@"blocked",@{@"reason":@"Apple Simplified Pinyin or original source unavailable"});if(original)CFRelease(original);CFRelease(root);return 77;}
 CFRetain(chosen);
 BOOL wasEnabled=[tisValue(chosen,kTISPropertyInputSourceIsEnabled) boolValue];OSStatus e=wasEnabled?noErr:TISEnableInputSource(chosen);
 OSStatus pick=e==noErr?TISSelectInputSource(chosen):e;waitMS(600);
 logEvent(@"select",@{@"enableStatus":@(e),@"selectStatus":@(pick),@"selected":currentIME(),@"previouslyEnabled":@(wasEnabled)});
 if(pick==noErr&&[currentIME() isEqual:imeID(chosen)]){
   trial(@"space",1);trial(@"escape",2);trial(@"switch",3);trial(@"switch",4);trial(@"space",5);
 }else logEvent(@"blocked",@{@"reason":@"TIS selection not established"});
 OSStatus restore=TISSelectInputSource(original);waitMS(250);NSString *restored=currentIME();
 OSStatus disabled=(!wasEnabled&&![restored isEqual:imeID(chosen)])?TISDisableInputSource(chosen):noErr;
 logEvent(@"finish",@{@"positiveHanControls":@(ace),@"skippedTrials":@(skipped),@"original":imeID(original),@"actualRestored":restored,@"restoreStatus":@(restore),@"disableStatus":@(disabled),@"interpretation":@"No Chinese space-key control or no composition evidence means no validation of system IME; Apple Pinyin only, not WeChat Pinyin."});
 CFRelease(chosen);CFRelease(original);CFRelease(root);return ace>0?0:77;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework Carbon -framework AppKit -framework ApplicationServices "$temp/ime.m" -o "$temp/ime"
"$temp/ime"
