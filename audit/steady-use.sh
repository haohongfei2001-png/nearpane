#!/bin/bash
# Disposable macOS runner; input is an already running exact candidate.
set -eu
: "${APP:?}" "${OUT:?}" "${STEADY_SECONDS:=600}" "${STEADY_SEED:=0}"
export APP OUT STEADY_SECONDS STEADY_SEED
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true ]]
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd -P); APP=$(cd "$APP" && pwd -P)
dir=$(cd "$(dirname "$0")" && pwd -P)
temp=$(mktemp -d); trap 'rm -rf "$temp"' EXIT
# Reuse the already exercised PID, AX inventory, capture and Unicode event helpers.
python3 - "$dir/ui.sh" "$temp/core.m" <<'PY'
from pathlib import Path
import sys
src = Path(sys.argv[1]).read_text().split("<<'OBJC'\n",1)[1].split("\nOBJC\n",1)[0]
Path(sys.argv[2]).write_text(src)
PY
cat > "$temp/steady.m" <<'OBJC'
#define main isolated_first_pass_main
#include "core.m"
#undef main

static double start, limit, activeTime, readTime;
static NSUInteger delivered, confirmed, misses, cycleNo;
static NSString *theme;
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static void journal(NSString *kind, NSDictionary *row) {
    NSMutableDictionary *fields=[row mutableCopy]; fields[@"round"]=@(cycleNo); fields[@"theme"]=theme ?: @"setup";
    logEvent(kind,fields);
}
static void checkResult(NSString *check, BOOL success, id expected, id observed) {
    if(success) confirmed++; else misses++;
    journal(@"readback",@{@"check":check,@"met":@(success),@"expected":expected ?: @"",@"observed":observed ?: @""});
}
static CGRect controlFrame(AXUIElementRef el) {
    id position=attr(el,@"AXPosition"), size=attr(el,@"AXSize");CGPoint origin;CGSize extent;
    if(!position || !size || CFGetTypeID((__bridge CFTypeRef)position)!=AXValueGetTypeID() ||
       CFGetTypeID((__bridge CFTypeRef)size)!=AXValueGetTypeID() ||
       !AXValueGetValue((__bridge AXValueRef)position,kAXValueCGPointType,&origin) ||
       !AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&extent) || extent.width<1 || extent.height<1)return CGRectNull;
    return (CGRect){origin, extent};
}
static BOOL matchesAtPoint(AXUIElementRef el, NSString *ident, CGPoint center) {
    AXUIElementRef desktop=AXUIElementCreateSystemWide(), hit=NULL;
    AXError rc=AXUIElementCopyElementAtPosition(desktop,center.x,center.y,&hit);CFRelease(desktop);
    if(rc!=kAXErrorSuccess || !hit)return NO;
    id current=CFBridgingRelease(hit);pid_t pid=0;AXUIElementGetPid((__bridge AXUIElementRef)current,&pid);
    if(pid!=app.processIdentifier)return NO;
    for(int depth=0;current && depth<12;depth++){
        AXUIElementRef node=(__bridge AXUIElementRef)current;
        if(CFEqual(node,el)||[scalar(attr(node,@"AXIdentifier")) isEqual:ident])return YES;
        current=attr(node,@"AXParent");
    }
    return NO;
}
static BOOL pointForControl(AXUIElementRef el, NSString *ident, CGPoint *point) {
    CGRect frame = controlFrame(el);
    if (CGRectIsEmpty(frame)) return NO;
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    if (matchesAtPoint(el, ident, center)) { *point = center; return YES; }
    if (![ident isEqual:@"notebook-editor-document"]) return NO;
    CGRect viewport = frame;
    id parent = attr(el, @"AXParent");
    for (NSUInteger depth = 0; parent && depth < 18; depth++) {
        AXUIElementRef ancestor = (__bridge AXUIElementRef)parent;
        NSString *role = scalar(attr(ancestor, @"AXRole"));
        if ([role isEqual:@"AXScrollArea"] || [role isEqual:@"AXWindow"]) {
            CGRect bounds = controlFrame(ancestor);
            if (!CGRectIsEmpty(bounds)) viewport = CGRectIntersection(viewport, bounds);
        }
        if ([role isEqual:@"AXWindow"] || [role isEqual:@"AXApplication"]) break;
        parent = attr(ancestor, @"AXParent");
    }
    if (CGRectIsEmpty(viewport)) return NO;
    const double fractions[] = {0.5, 0.25, 0.75};
    for (NSUInteger i = 0; i < 3; i++) {
        CGPoint probe = CGPointMake(CGRectGetMidX(viewport), CGRectGetMinY(viewport) + fractions[i] * viewport.size.height);
        if (matchesAtPoint(el, ident, probe)) {
            journal(@"visible editor hit", @{@"center":@[@(center.x), @(center.y)], @"verified":@[@(probe.x), @(probe.y)]});
            *point = probe; return YES;
        }
    }
    static NSUInteger frames;
    if (frames++ < 2) snap([NSString stringWithFormat:@"editor-hit-miss-%lu",(unsigned long)cycleNo], YES);
    return NO;
}
static BOOL pressControl(NSString *ident,BOOL physicalOnly) {
    if(now()>=limit || app.isTerminated) return NO;
    double inv=now(); inventory(); readTime+=now()-inv;
    AXUIElementRef item=(__bridge AXUIElementRef)elements[ident];
    if(!item){journal(@"unavailable",@{@"id":ident});return NO;}
    CGPoint point;double prep=now();BOOL safeHit=CGPreflightPostEventAccess()&&pointForControl(item,ident,&point);readTime+=now()-prep;
    if(safeHit){
        double t=now();CGEventType kinds[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
        for(int i=0;i<3;i++){CGEventRef ev=CGEventCreateMouseEvent(NULL,kinds[i],point,kCGMouseButtonLeft);
            if(!ev)return NO;
            if(i>0) CGEventSetIntegerValueField(ev,kCGMouseEventClickState,1);
            CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);if(i==1)waitMS(38);}
        double seconds=now()-t;activeTime+=seconds;delivered++;
        journal(@"press",@{@"id":ident,@"method":@"CG mouse verified via system hit test and candidate PID",@"point":@[@(point.x),@(point.y)],@"dispatchSeconds":@(seconds)});
        waitMS(300);return YES;
    }
    if(physicalOnly){journal(@"unavailable",@{@"input":ident,@"reason":@"no verified editor hit at a tested point"});return NO;}
    double t=now(); AXError rc=AXUIElementPerformAction(item,kAXPressAction); double seconds=now()-t; activeTime+=seconds;
    if(rc==kAXErrorSuccess)delivered++;
    journal(@"press",@{@"id":ident,@"method":@"AXPress",@"ax":@(rc),@"dispatchSeconds":@(seconds)});
    waitMS(270);
    // Some SwiftUI releases have dispatched a toggle and then returned kAXErrorFailure.
    // Never retry that click. Permit a subsequent independent control or state query to verify the result.
    return rc==kAXErrorSuccess || rc==kAXErrorFailure;
}
static BOOL tap(NSString *ident){return pressControl(ident,NO);}
static BOOL focusForTyping(NSString *ident){
    if(!pressControl(ident,YES))return NO;
    inventory();
    AXUIElementRef el=(__bridge AXUIElementRef)elements[ident];
    id focused=attr(root,@"AXFocusedUIElement");
    NSString *focusedID=focused?scalar(attr((__bridge AXUIElementRef)focused,@"AXIdentifier")):@"";
    BOOL same=el && focused && (CFEqual(el,(__bridge AXUIElementRef)focused)||[focusedID isEqual:ident]);
    pid_t front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    journal(@"keyboard focus",@{@"requested":ident,@"actual":focusedID?:@"",@"frontPID":@(front),@"hostPID":@(app.processIdentifier),@"matched":@(same),@"sessionFlags":@(CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState))});
    return same && front==app.processIdentifier;
}
static NSString *valueOf(NSString *idn) {
    double t=now(); inventory();
    AXUIElementRef el=(__bridge AXUIElementRef)elements[idn]; id v=el?attr(el,@"AXValue"):nil;
    readTime+=now()-t;
    return [v isKindOfClass:NSString.class]? v:scalar(v);
}
static void validatePresence(NSString *idn) {
    double t=now();inventory();readTime+=now()-t;checkResult(@"expected control visible", elements[idn]!=nil,idn, @([elements objectForKey:idn]!=nil));
}
static BOOL enterMarker(NSString *idn,NSString *token,BOOL replace) {
    if(now()>=limit || app.isTerminated) return NO;
    double t=now();inventory();readTime+=now()-t;AXUIElementRef el=(__bridge AXUIElementRef)elements[idn];
    if(!el || !CGPreflightPostEventAccess()){journal(@"unavailable",@{@"input":idn,@"post":@(CGPreflightPostEventAccess())});return NO;}
    if(!focusForTyping(idn))return NO;
    el=(__bridge AXUIElementRef)elements[idn];
    if(!el)return NO;
    t=now();
    if(replace){
        for(int i=0;i<2;i++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,0,i==0);CGEventSetFlags(e,kCGEventFlagMaskCommand);CGEventPostToPid(app.processIdentifier,e);CFRelease(e);}
    } else {
        id existing=attr(el,@"AXValue"); if([existing isKindOfClass:NSString.class]){
            CFRange end=CFRangeMake([existing length],0); AXValueRef range=AXValueCreate(kAXValueCFRangeType,&end);
            AXUIElementSetAttributeValue(el,kAXSelectedTextRangeAttribute,range); CFRelease(range);}
    }
    UniChar chars[128];NSUInteger len=MIN(token.length,128);[token getCharacters:chars range:NSMakeRange(0,len)];
    for(int i=0;i<2;i++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,0,i==0);CGEventSetFlags(e,0);CGEventKeyboardSetUnicodeString(e,len,chars);CGEventPostToPid(app.processIdentifier,e);CFRelease(e);}
    activeTime+=now()-t;
    waitMS(330);
    NSString *v=valueOf(idn);BOOL seen=[v containsString:token]; if(seen)delivered++;
    checkResult(@"typed marker visible",seen,token,@{@"field":idn,@"length":@(v.length)});
    return seen;
}
// AX has a top-left origin. Calibrate only the observed single-display,
// right-docked run. Without that evidence retain the raw target and verdict.
static CGRect sidebarWindowFrame(void){
    inventory();
    id board=elements[@"nearpane-domain-button-board"] ?: elements[@"sidebar-module-scroll"];
    id window=board ? attr((__bridge AXUIElementRef)board,@"AXWindow") : nil;
    return window ? controlFrame((__bridge AXUIElementRef)window) : CGRectNull;
}
static CGRect rightDockWorkArea(CGRect visible, CGRect panel){
    if(CGRectIsEmpty(panel) || !CGRectIntersectsRect(visible,panel) ||
       CGRectGetMinX(panel)<CGRectGetMidX(visible) ||
       fabs(CGRectGetMaxX(visible)-CGRectGetMaxX(panel))>12 ||
       CGRectGetMinX(panel)-CGRectGetMinX(visible)<740) return CGRectNull;
    visible.size.width=CGRectGetMinX(panel)-CGRectGetMinX(visible);
    return visible;
}
static CGSize resizeRequest(BOOL compact, BOOL boundary, CGRect area){
    if(boundary || CGRectIsEmpty(area))return compact ? CGSizeMake(740,550) : CGSizeMake(910,635);
    return compact ? CGSizeMake(740,560) : CGSizeMake(MAX(740,MIN(910,area.size.width-8)),635);
}
static void windowSize(BOOL compact){
    if(now()>=limit || app.isTerminated)return;
    double t=now(); NSArray *wins=attr(root,@"AXWindows"); AXUIElementRef window=NULL; CGSize current=CGSizeZero;double largestArea=0;
    for(id v in wins){
        AXUIElementRef w=(__bridge AXUIElementRef)v;id s=attr(w,@"AXSize");CGSize z;
        if(!s || CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID() || !AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&z))continue;
        if(z.width>=500 && z.height>=350 && z.width*z.height>largestArea){window=w;current=z;largestArea=z.width*z.height;}
    }
    readTime+=now()-t;
    if(!window){journal(@"unavailable",@{@"action":@"resize",@"reason":@"no management window"});return;}
    t=now();
    CGRect visible=CGRectNull, panel=CGRectNull, area=CGRectNull;
    if(NSScreen.screens.count==1){
        NSScreen *screen=NSScreen.screens.firstObject;
        visible=screen.visibleFrame;
        visible.origin.y=CGRectGetMaxY(screen.frame)-CGRectGetMaxY(visible);
        panel=sidebarWindowFrame();
        area=rightDockWorkArea(visible,panel);
    }
    readTime+=now()-t;
    // Keep the original 910-wide and 550-high probes, interleaved with
    // ordinary resizing inside the measured work area. No extra setter retries.
    BOOL calibrated=!CGRectIsEmpty(area);
    BOOL boundary=!calibrated || ((cycleNo/6)%4)<2;
    CGSize target=resizeRequest(compact,boundary,area);
    if(CGSizeEqualToSize(current,target))return;
    CGSize expected=target;
    if(calibrated)expected.width=MIN(target.width,area.size.width);
    AXValueRef n=AXValueCreate(kAXValueCGSizeType,&target);t=now();AXError rc=AXUIElementSetAttributeValue(window,kAXSizeAttribute,n);
    activeTime+=now()-t;CFRelease(n);if(rc==kAXErrorSuccess)delivered++;
    waitMS(300);t=now();
    CGRect first=controlFrame(window);
    CGSize actual=CGRectIsEmpty(first)?CGSizeZero:first.size;
    readTime+=now()-t;
    BOOL changed=fabs(current.width-actual.width)>1||fabs(current.height-actual.height)>1;
    journal(@"resize",@{@"ax":@(rc),@"before":@[@(current.width),@(current.height)],@"request":@[@(target.width),@(target.height)],@"actual":@[@(actual.width),@(actual.height)]});
    BOOL reached=fabs(actual.width-target.width)<1 && fabs(actual.height-target.height)<1;
    BOOL fitted=fabs(actual.width-expected.width)<1 && fabs(actual.height-expected.height)<1;
    checkResult(expected.width<target.width ? @"management window fitted to measured sidebar edge" : @"management window reached requested size",
                fitted,@[@(expected.width),@(expected.height)],@[@(actual.width),@(actual.height)]);
    journal(@"resize outcome",@{@"changed":@(changed),@"reached":@(reached),@"fitted":@(fitted),
                                @"setterResult":@(rc),@"method":@"AXSetSize",@"boundary":@(boundary),
                                @"calibrated":@(calibrated),@"screen":NSStringFromRect(visible),
                                @"sidebar":NSStringFromRect(panel),@"first":NSStringFromRect(first)});
    if(calibrated){
        waitMS(180);t=now();
        CGRect after=controlFrame(window), other=sidebarWindowFrame();
        readTime+=now()-t;
        BOOL stable=!CGRectIsEmpty(first) && CGRectEqualToRect(first,after);
        BOOL clear=stable && CGRectContainsRect(area,after) && !CGRectIsEmpty(other)
                   && CGRectEqualToRect(panel,other) && !CGRectIntersectsRect(after,other);
        checkResult(@"management window stable and clear of sidebar",clear,NSStringFromRect(area),
                    @{@"window":NSStringFromRect(after),@"sidebar":NSStringFromRect(other),@"stable":@(stable)});
    }
}
static void ensureEnabled(NSString *suffix){
    NSString *control=[@"module-enabled-com.holdsnow.nearpane." stringByAppendingString:suffix];NSString *value=valueOf(control);
    if([value isEqual:@"0"] && tap(control)){waitMS(400);checkResult(@"module enabled",[valueOf(control) isEqual:@"1"],@"1",valueOf(control));}
}
static void notebook(NSString *token){
    if(!tap(@"main-nav-library") || !tap(@"settings-nav-memoArchive"))return;
    if(!enterMarker(@"notebook-editor-document",token,NO))return;
    if(!tap(@"main-nav-settings")||!tap(@"main-nav-library")||!tap(@"settings-nav-memoArchive"))return;
    NSString *v=valueOf(@"notebook-editor-document");checkResult(@"notebook survived navigation",[v containsString:token],token,@(v.length));
    inventory();
    if(!elements[@"notebook-search"]){
        NSString *openSearch=elements[@"notebook-resume-search"]?@"notebook-resume-search":@"notebook-show-search";
        if(!tap(openSearch))return;
    }
    if(enterMarker(@"notebook-search",token,YES)){
        NSString *count=valueOf(@"notebook-search-count");
        NSArray *parts=[count componentsSeparatedByString:@"/"];
        BOOL found=parts.count==2 && [parts[0] integerValue]>0 && [parts[1] integerValue]>0;
        checkResult(@"notebook search has visible match",found,token,count);
        // Keep the first miss. Observe the same query without more input.
        if(!found && now()<limit){
            for(int probe=0;probe<3;probe++){
                if(probe)waitMS(probe==1?420:1050);
                inventory();
                id focus=attr(root,@"AXFocusedUIElement");
                NSString *fid=focus?scalar(attr((__bridge AXUIElementRef)focus,@"AXIdentifier")):@"";
                NSString *q=valueOf(@"notebook-search")?:@"";
                NSString *state=valueOf(@"notebook-search-count")?:@"";
                NSString *body=valueOf(@"notebook-editor-document")?:@"";
                journal(@"match count recheck",@{@"probe":@(probe),@"token":token,@"focus":fid?:@"",
                    @"query":q,@"bodyHasToken":@([body containsString:token]),@"count":state,
                    @"frontPID":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier)});
                snap([NSString stringWithFormat:@"match-recheck-%lu-%d",(unsigned long)cycleNo,probe],YES);
                if(![q isEqual:token])break;
            }
        }
        if(found && tap(@"notebook-search-next")){
            inventory();
            AXUIElementRef editor=(__bridge AXUIElementRef)elements[@"notebook-editor-document"];
            id selected=editor?attr(editor,@"AXSelectedText"):nil;
            checkResult(@"selected match text", [selected isEqual:token],token,selected);
            static NSUInteger selectionProbes;
            if (![selected isEqual:token] && selectionProbes < 2) {
                selectionProbes++;
                NSString *label = [NSString stringWithFormat:@"selection-miss-%lu", (unsigned long)cycleNo];
                for (NSUInteger pass = 0; pass < 2; pass++) {
                    if (pass) waitMS(650);
                    inventory();
                    AXUIElementRef current = (__bridge AXUIElementRef)elements[@"notebook-editor-document"];
                    id focus = attr(root, @"AXFocusedUIElement");
                    id rangeValue = current ? attr(current, @"AXSelectedTextRange") : nil;
                    CFRange range = CFRangeMake(-1, 0);
                    if (rangeValue && CFGetTypeID((__bridge CFTypeRef)rangeValue) == AXValueGetTypeID())
                        AXValueGetValue((__bridge AXValueRef)rangeValue, kAXValueCFRangeType, &range);
                    id read = current ? attr(current, @"AXSelectedText") : nil;
                    NSString *body = current ? scalar(attr(current, @"AXValue")) : @"";
                    journal(@"selection diagnostic", @{
                        @"expected":token, @"phase":@(pass), @"editorFound":@(current != NULL),
                        @"text":read ?: @"", @"range":@[@(range.location), @(range.length)],
                        @"containsToken":@([body containsString:token]),
                        @"focus":focus ? scalar(attr((__bridge AXUIElementRef)focus, @"AXIdentifier")) ?: @"" : @"",
                        @"frontPID":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),
                        @"query":valueOf(@"notebook-search") ?: @"", @"count":valueOf(@"notebook-search-count") ?: @""});
                    snap([label stringByAppendingString:pass ? @"-later" : @"-immediate"], YES);
                }
            }
        }
    }
}
static BOOL clearTaskFilter(void) {
    NSString *ident=@"tasks-search";
    if(!valueOf(ident).length)return YES;
    inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[ident];
    if(!f||!CGPreflightPostEventAccess())return NO;
    if(!focusForTyping(ident))return NO;
    double t=now();
    const int codes[]={0,0,51,51};
    for(int i=0;i<4;i++){
        CGEventRef e=CGEventCreateKeyboardEvent(NULL,codes[i],i%2==0);
        CGEventSetFlags(e,i<2?kCGEventFlagMaskCommand:0);
        CGEventPostToPid(app.processIdentifier,e);CFRelease(e);
    }
    activeTime+=now()-t;waitMS(320);
    BOOL cleared=!valueOf(ident).length;
    if(cleared)delivered++;
    checkResult(@"prior task search cleared",cleared,@"empty",valueOf(ident));return cleared;
}
static void taskFlow(NSString *token){
    if(!tap(@"main-nav-modules"))return;ensureEnabled(@"tasks");
    if(!tap(@"main-nav-library")||!tap(@"settings-nav-tasksArchive"))return;
    // Previous scenarios legitimately leave the search term in the disposable test UI.
    if(!clearTaskFilter()){journal(@"unavailable",@{@"action":@"create unfiltered task",@"reason":@"could not clear current search by keyboard"});return;}
    NSArray *before=keys(@"task-board-editor-");if(!tap(@"tasks-add"))return;
    NSMutableArray *delta=[keys(@"task-board-editor-") mutableCopy];[delta removeObjectsInArray:before];
    checkResult(@"new task editor",delta.count==1,@"one new UUID",@(delta.count));if(delta.count!=1){
        // Keep the original miss. Re-observe without adding another task or sending any keys.
        for(int probe=0;probe<2;probe++){
            if(probe)waitMS(720);
            inventory();
            NSArray *visible=keys(@"task-board-editor-");
            id focus=attr(root,@"AXFocusedUIElement");
            NSString *fid=focus?scalar(attr((__bridge AXUIElementRef)focus,@"AXIdentifier")):@"";
            journal(@"task editor recheck",@{@"probe":@(probe),@"before":before,@"visible":visible,@"focus":fid?:@"",
                @"query":valueOf(@"tasks-search")?:@"",@"frontPID":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier)});
            snap([NSString stringWithFormat:@"add-recheck-%lu-%d",(unsigned long)cycleNo,probe],YES);
        }
        return;
    }
    NSString *idn=delta[0];if(!enterMarker(idn,token,NO))return;
    NSString *toggle=[idn stringByReplacingOccurrencesOfString:@"editor-" withString:@"toggle-"];
    inventory();AXUIElementRef control=(__bridge AXUIElementRef)elements[toggle];NSString *beforeLabel=control ? scalar(attr(control,@"AXDescription")) : @"";
    if(!tap(toggle))return;
    inventory();control=(__bridge AXUIElementRef)elements[toggle];NSString *afterLabel=control ? scalar(attr(control,@"AXDescription")) : @"";
    if(beforeLabel.length && afterLabel.length)checkResult(@"completion label changed",![beforeLabel isEqual:afterLabel],beforeLabel,afterLabel);
    if(!enterMarker(@"tasks-search",token,YES))return;
    NSArray *found=keys(@"task-board-editor-");checkResult(@"task search matches new identity",[found containsObject:idn],idn,@(found.count));
    if(!tap(@"main-nav-settings")||!tap(@"main-nav-library")||!tap(@"settings-nav-tasksArchive")){
        journal(@"partial",@{@"action":@"task navigation not completed",@"limitReached":@(now()>=limit)});
        return;
    }
    checkResult(@"task text survived navigation",[valueOf(idn) containsString:token],token,idn);
}
static void settings(BOOL compact){
    tap(@"main-nav-settings");windowSize(compact);
    NSArray *ids=compact?@[@"dimensions",@"permissions",@"displays",@"app"]:@[@"general",@"displays",@"app",@"permissions"];
    NSDictionary *expected=@{@"general":@"settings-menu-bar-icon",@"displays":@"sidebar-width",@"dimensions":@"nearpane-accent",@"permissions":@"settings-permission-accessibility",@"app":@"settings-installed-version"};
    for(NSString *part in ids){if(tap([@"settings-nav-" stringByAppendingString:part]))validatePresence(expected[part]);}
}
static void archive(void){
    if(tap(@"main-nav-modules")){
        ensureEnabled(@"files");
        ensureEnabled(@"riftlet");
    }
    if(!tap(@"main-nav-library"))return;
    if(tap(@"settings-nav-fileArchive") && tap(@"archive-file-settings")){
        if(tap(@"main-go-back"))validatePresence(@"archive-file-settings");
    }
    if(!tap(@"main-nav-library"))return;
    inventory();
    if(!elements[@"settings-nav-screenshotArchive"]){
        journal(@"archive not available",@{@"id":@"settings-nav-screenshotArchive"});
        if(!pressControl(@"main-nav-settings",YES) ||
           !pressControl(@"main-module-nav-com.holdsnow.nearpane.riftlet",YES))return;
        validatePresence(@"settings-tray-default-capture");
        if(pressControl(@"settings-manage-module",YES)){
            inventory();
            for(NSString *action in @[@"download",@"download-retry",@"enabled"]){
                NSString *control=[NSString stringWithFormat:@"module-%@-com.holdsnow.nearpane.riftlet",action];
                if(elements[control]){validatePresence(control);break;}
            }
        }
        return;
    }
    if(!pressControl(@"settings-nav-screenshotArchive",YES))return;
    if(tap(@"archive-tray-settings")){
        validatePresence(@"settings-tray-default-capture");
        if(tap(@"main-go-back"))validatePresence(@"archive-tray-settings");
    }
}
static void sidebar(BOOL inverse){
    NSArray *seq=inverse?@[@"memo",@"lyrictile",@"memo"]:@[@"lyrictile",@"memo",@"files"];
    for(NSString *suffix in seq){
        NSString *m=[@"com.holdsnow.nearpane." stringByAppendingString:suffix];
        NSString *idn=[@"nearpane-domain-" stringByAppendingString:m], *workspace=[@"nearpane-domain-workspace-" stringByAppendingString:m];
        inventory();if(!elements[idn])tap(@"nearpane-domain-more");
        if(tap(idn)){inventory();if(!elements[workspace]){inventory();if(!elements[idn])tap(@"nearpane-domain-more");tap(idn);}
            validatePresence(workspace);}
    }
}
static void summary(NSString *reason){
    double wall=now()-start;
    NSDictionary *s=@{@"stop":reason,@"roundsStarted":@(cycleNo),@"deliveredActions":@(delivered),@"positiveReadbacks":@(confirmed),@"unmetReadbacks":@(misses),
        @"wallSeconds":@(wall),@"timedEventDispatchSeconds":@(activeTime),@"timedAXQuerySeconds":@(readTime),
        @"observationAndOtherSeconds":@(MAX(0,wall-activeTime-readTime)),@"pid":@(app.processIdentifier),
        @"accounting":@"Only measured event dispatch and query intervals are timed by category. Remainder includes transition observation, screenshots and driver overhead. Wall time is not human input time."};
    NSData *d=[NSJSONSerialization dataWithJSONObject:s options:NSJSONWritingPrettyPrinted error:nil];
    [d writeToFile:[out stringByAppendingPathComponent:@"steady-summary.json"] atomically:YES];
}
int main(void){@autoreleasepool {
    NSDictionary *env=NSProcessInfo.processInfo.environment;start=now();limit=start+MAX(1,MIN([env[@"STEADY_SECONDS"] integerValue],3500));
    NSUInteger seed=[env[@"STEADY_SEED"] integerValue];
    out=env[@"OUT"];NSString *lp=[out stringByAppendingPathComponent:@"steady-events.jsonl"];
    [NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
    NSString *path=[env[@"APP"] stringByResolvingSymlinksInPath];
    for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications)
      if([[p.bundleURL.path stringByResolvingSymlinksInPath] isEqual:path]){app=p;break;}
    if(!app){journal(@"blocked",@{@"reason":@"exact candidate is not running"});summary(@"no candidate");return 3;}
    root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,0.8);
    journal(@"environment",@{@"path":path,@"pid":@(app.processIdentifier),@"ax":@(AXIsProcessTrusted()),@"post":@(CGPreflightPostEventAccess()),@"screen":@(CGPreflightScreenCaptureAccess()),@"seed":@(seed)});
    if(!AXIsProcessTrusted()){summary(@"AX unavailable");return 77;}
    run(@"/usr/bin/open",@[path]);waitMS(600);
    if(!keys(@"main-nav-").count){summary(@"no management controls exposed to AX");return 77;}
    NSString *later=@"product-permission-guidance-close";
    inventory();
    AXUIElementRef closeGuide=(__bridge AXUIElementRef)elements[later];
    CGPoint verifiedPoint;
    if(closeGuide && CGPreflightPostEventAccess() && pointForControl(closeGuide,later,&verifiedPoint)){
        snap(@"guide-visible-before-later",YES);
        CGEventType phases[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
        for(int i=0;i<3;i++){
            CGEventRef e=CGEventCreateMouseEvent(NULL,phases[i],verifiedPoint,kCGMouseButtonLeft);
            if(!e)return 1;
            if(i)CGEventSetIntegerValueField(e,kCGMouseEventClickState,1);
            CGEventPost(kCGHIDEventTap,e);CFRelease(e);
            if(i==1)waitMS(40);
        }
        waitMS(350);inventory();
        journal(@"defer permission guide",@{@"point":@[@(verifiedPoint.x),@(verifiedPoint.y)],@"pid":@(app.processIdentifier),@"guideClosed":@(elements[later]==nil)});
        snap(@"after-later",YES);
    }
    if([env[@"NP_MODULE_VISIT"] boolValue]){
        theme=@"fresh-module-availability";
        NSString *download=@"module-download-com.holdsnow.nearpane.riftlet", *retry=@"module-download-retry-com.holdsnow.nearpane.riftlet", *enabled=@"module-enabled-com.holdsnow.nearpane.riftlet", *tasks=@"module-enabled-com.holdsnow.nearpane.tasks";
        BOOL music = [env[@"NP_MUSIC_REINSTALL"] boolValue];
        if (music) {
            download=@"module-download-com.holdsnow.nearpane.lyrictile";
            retry=@"module-download-retry-com.holdsnow.nearpane.lyrictile";
            enabled=@"module-enabled-com.holdsnow.nearpane.lyrictile";
            if (!pressControl(@"nearpane-domain-com.holdsnow.nearpane.lyrictile", YES)) return 79;
            snap(@"00-music-first-click", YES);
        }
        if(!pressControl(@"main-nav-modules",YES))return 79;
        snap(@"01-modules",YES);
        for(int i=0;i<2;i++){
            inventory();
            journal(@"before-download",@{@"download":@(elements[download]!=nil),@"retry":@(elements[retry]!=nil),@"installed":@(elements[enabled]!=nil)});
            NSString *action = i || (music && !elements[download] && elements[retry]) ? retry : download;
            if(!pressControl(action,YES))break;
            if(i){
                pressControl(@"main-nav-settings",YES);
                snap(@"04-away",YES);
                pressControl(@"main-nav-modules",YES);
            }
            for(int j=0;j<10;j++){
                inventory();
                journal(@"module-state",@{@"attempt":@(i+1),@"sample":@(j),@"retry":@(elements[retry]!=nil),@"installed":@(elements[enabled]!=nil)});
                if(j==0)snap(i?@"05-return":@"02-immediate",YES);
                if(elements[retry]||elements[enabled])break;
                waitMS(650);
            }
            waitMS(800);snap(i?@"06-retried":@"03-settled",YES);
            inventory();if(!elements[retry])break;
        }
        if (music) {
            if ([valueOf(enabled) isEqual:@"0"]) pressControl(enabled,YES);
            pressControl(@"main-nav-settings",YES);
            if (pressControl(@"nearpane-domain-com.holdsnow.nearpane.lyrictile",YES)) snap(@"07-music-return",YES);
            inventory();
            journal(@"music-result",@{@"workspace":@(elements[@"nearpane-domain-workspace-com.holdsnow.nearpane.lyrictile"]!=nil)});
            summary(@"music reinstall visit ended");CFRelease(root);return 0;
        }
        if([valueOf(tasks) isEqual:@"0"])pressControl(tasks,YES);
        waitMS(800);snap(@"07-tasks",YES);
        if([valueOf(enabled) isEqual:@"0"])pressControl(enabled,YES);
        waitMS(500);
        if ([env[@"NP_CAPTURE_BOARD_RETURN"] boolValue]) {
            NSString *camera=@"nearpane-domain-com.holdsnow.nearpane.riftlet";
            NSString *cancel=@"tray-capture-cancel";
            NSString *memo=@"nearpane-domain-com.holdsnow.nearpane.memo";
            inventory();
            if (!elements[camera] && elements[@"nearpane-domain-more"]) pressControl(@"nearpane-domain-more",YES);
            BOOL opened=pressControl(camera,YES);
            waitMS(450);snap(@"08-camera-default",YES);inventory();
            BOOL activeAfterOpen=elements[cancel]!=nil;
            BOOL region=opened && activeAfterOpen && pressControl(@"tray-capture-mode-region",YES);
            waitMS(350);snap(@"09-camera-region",YES);inventory();
            BOOL cancelled=opened && elements[cancel] && pressControl(cancel,YES);
            waitMS(350);snap(@"10-camera-cancel",YES);inventory();
            BOOL returned=elements[cancel]==nil && elements[@"tray-content"]!=nil;
            BOOL reopened=cancelled && returned && pressControl(camera,YES);
            waitMS(350);inventory();
            BOOL secondCapture=elements[cancel]!=nil;
            BOOL switched=reopened && secondCapture && pressControl(memo,YES);
            waitMS(350);snap(@"11-return-notebook",YES);inventory();
            journal(@"camera-board-return",@{@"opened":@(opened),@"activeAfterOpen":@(activeAfterOpen),
                @"postedRegionClick":@(region),@"postedCancelClick":@(cancelled),@"toolbarClosedTrayVisible":@(returned),
                @"reopened":@(reopened),@"secondCaptureActive":@(secondCapture),@"postedNotebookClick":@(switched),
                @"notebookVisible":@(elements[@"quick-notes-editor"]!=nil),@"cancelStillVisible":@(elements[cancel]!=nil)});
            summary(@"camera board return visit ended");CFRelease(root);return 0;
        }
        if(pressControl(@"main-nav-library",YES)){
            snap(@"08-library",YES);
            if(pressControl(@"settings-nav-tasksArchive",YES))snap(@"09-tasks-archive",YES);
            if(pressControl(@"settings-nav-screenshotArchive",YES))snap(@"10-shot-archive",YES);
        }
        pressControl(@"main-nav-modules",YES);snap(@"11-revisit",YES);
        journal(@"last-state",@{@"tasks":valueOf(tasks)?:@"",@"capture":valueOf(enabled)?:@"",@"retry":@(elements[retry]!=nil)});
        summary(@"module visit ended");CFRelease(root);return 0;
    }
    NSUInteger noProgress=0;NSArray *themes=@[@"settings-navigation",@"notebook-edit-and-search",@"file-and-screenshot-settings",@"task-create-complete-search",@"sidebar-switch-and-return",@"resize-and-cross-module"];
    while(now()<limit&&!app.isTerminated){@autoreleasepool{
      NSUInteger i=(seed+cycleNo)%themes.count;cycleNo++;theme=themes[i];NSUInteger prior=confirmed, priorDispatch=delivered;
      NSString *token=[NSString stringWithFormat:@"A8-%u-%lu-%lu",(unsigned)getpid(),(unsigned long)seed,(unsigned long)cycleNo];
      if(i==0)settings((cycleNo/6+seed)%2==0);else if(i==1)notebook(token);else if(i==2)archive();
      else if(i==3)taskFlow(token);else if(i==4)sidebar((cycleNo/6+seed)%2==0);
      else {windowSize((cycleNo/6+seed)%2==0);if(tap(@"main-nav-modules") && tap(@"main-nav-library") && tap(@"settings-nav-memoArchive")) validatePresence(@"notebook-editor-document");else journal(@"partial",@{@"action":@"memo navigation not completed after resize",@"limitReached":@(now()>=limit)});}
      journal(@"round",@{@"delivered":@(delivered-priorDispatch),@"readbacks":@(confirmed-prior)});
      if(cycleNo<=6 && now()<limit){
          NSString *label=[NSString stringWithFormat:@"steady-%02lu-%@",(unsigned long)cycleNo,theme];
          for(int phase=0;phase<2;phase++){
              NSArray *stack=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID));
              NSMutableArray *windows=[NSMutableArray array];
              for(NSDictionary *w in stack){
                  [windows addObject:@{@"owner":w[@"kCGWindowOwnerName"]?:@"",@"pid":w[@"kCGWindowOwnerPID"]?:@0,
                      @"id":w[@"kCGWindowNumber"]?:@0,@"rect":w[@"kCGWindowBounds"]?:@{},@"layer":w[@"kCGWindowLayer"]?:@0,
                      @"alpha":w[@"kCGWindowAlpha"]?:@0}];
              }
              journal(@"snapshot windows",@{@"label":label,@"phase":phase?@"after":@"before",@"frontPID":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),@"windows":windows});
              if(phase==0)snap(label,YES);
          }
      }
      noProgress=confirmed>prior?0:noProgress+1;
      summary(@"running");
      if(noProgress>=6){summary(@"complete rotation without a positive readback");return 78;}
    }}
    summary(app.isTerminated?@"candidate exited":@"requested time budget elapsed");CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$temp/steady.m" -o "$temp/steady"
"$temp/steady"
