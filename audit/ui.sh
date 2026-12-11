#!/bin/bash
set -euo pipefail
: "${APP:?set APP to candidate bundle path}"
: "${OUT:?set OUT to evidence directory}"
mkdir -p "$OUT"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
cat > "$tmp_dir/walk.m" <<'OBJC'
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <unistd.h>

static NSRunningApplication *app;
static AXUIElementRef root;
static NSString *out;
static NSMutableArray *events;
static NSMutableDictionary *elements;
static NSMutableSet *visited;
static NSFileHandle *logFile;

static void waitMS(int ms) { [NSThread sleepForTimeInterval:ms / 1000.0]; }
static void logEvent(NSString *kind, NSDictionary *fields) {
    NSMutableDictionary *row = [fields mutableCopy];
    row[@"kind"] = kind;
    row[@"uptime"] = @(NSProcessInfo.processInfo.systemUptime);
    NSData *data = [NSJSONSerialization dataWithJSONObject:row options:0 error:nil];
    if (data) {
        [logFile writeData:data];
        [logFile writeData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [logFile synchronizeFile];
        printf("%s\n", [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] UTF8String]);
        fflush(stdout);
    }
}
static int run(NSString *command, NSArray *args) {
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:command]; task.arguments = args;
    NSError *err; if (![task launchAndReturnError:&err]) return -1;
    [task waitUntilExit]; return task.terminationStatus;
}
static id attr(AXUIElementRef node, NSString *key) {
    CFTypeRef result = NULL;
    if (AXUIElementCopyAttributeValue(node, (__bridge CFStringRef)key, &result) != kAXErrorSuccess || !result) return nil;
    return CFBridgingRelease(result);
}
static NSString *scalar(id v) {
    NSString *s = [v isKindOfClass:NSString.class] ? v : ([v isKindOfClass:NSNumber.class] ? [v stringValue] : @"");
    return s.length > 220 ? [s substringToIndex:220] : s;
}
static void walk(AXUIElementRef node, int depth) {
    if (!node || depth > 28 || visited.count >= 750) return;
    id box = (__bridge id)node;
    if ([visited containsObject:box]) return;
    [visited addObject:box];
    NSString *role = scalar(attr(node, @"AXRole")), *ident = scalar(attr(node, @"AXIdentifier"));
    NSString *title = scalar(attr(node, @"AXTitle")), *desc = scalar(attr(node, @"AXDescription"));
    NSString *value = scalar(attr(node, @"AXValue"));
    NSMutableDictionary *row = [@{@"role":role, @"depth":@(depth)} mutableCopy];
    if (ident.length) { row[@"id"] = ident; if (!elements[ident]) elements[ident] = box; }
    if (title.length) row[@"title"] = title;
    if (desc.length) row[@"description"] = desc;
    if (value.length) row[@"value"] = value;
    if (ident.length || title.length || desc.length || value.length || [role isEqual:@"AXWindow"]) [events addObject:row];
    for (id child in attr(node, @"AXChildren")) walk((__bridge AXUIElementRef)child, depth+1);
}
static void inventory(void) {
    events = [NSMutableArray new]; visited = [NSMutableSet new]; elements = [NSMutableDictionary new];
    NSArray *windows = attr(root, @"AXWindows");
    for (id w in windows) walk((__bridge AXUIElementRef)w, 0);
}
static NSArray *winList(void) {
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    NSMutableArray *wins = [NSMutableArray new];
    for (NSDictionary *w in all) {
        if ([w[(__bridge NSString *)kCGWindowOwnerPID] intValue] != app.processIdentifier) continue;
        [wins addObject:@{@"id":w[(__bridge NSString *)kCGWindowNumber] ?: @0, @"bounds":w[(__bridge NSString *)kCGWindowBounds] ?: @{},
            @"layer":w[(__bridge NSString *)kCGWindowLayer] ?: @0, @"title":w[(__bridge NSString *)kCGWindowName] ?: @""}];
    }
    return wins;
}
static void snap(NSString *stage, BOOL shot) {
    if (AXIsProcessTrusted()) inventory();
    NSArray *wins = winList();
    NSMutableDictionary *result = [@{@"stage":stage, @"front":NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier ?: @"",
        @"windows":wins, @"axCount":@(events.count)} mutableCopy];
    NSString *prefix = [out stringByAppendingPathComponent:stage];
    if (AXIsProcessTrusted()) {
        NSData *d = [NSJSONSerialization dataWithJSONObject:events ?: @[] options:NSJSONWritingPrettyPrinted error:nil];
        [d writeToFile:[prefix stringByAppendingString:@"-ax.json"] atomically:YES];
    }
    if (shot && wins.count) {
        int rc = run(@"/usr/sbin/screencapture", @[@"-x",@"-t",@"png",[prefix stringByAppendingString:@".png"]]);
        result[@"desktopCaptureExit"] = @(rc);
    }
    logEvent(@"snapshot",result);
}
static BOOL press(NSString *ident) {
    inventory(); AXUIElementRef el = (__bridge AXUIElementRef)elements[ident];
    if (!el) { logEvent(@"control", @{@"id":ident,@"result":@"unavailable in current AX windows"}); return NO; }
    double t = NSProcessInfo.processInfo.systemUptime;
    AXError rc = AXUIElementPerformAction(el, kAXPressAction);
    logEvent(@"control", @{@"id":ident,@"axPress":@(rc),@"dispatchMS":@((NSProcessInfo.processInfo.systemUptime-t)*1000)});
    waitMS(350); return rc == kAXErrorSuccess;
}
static NSArray *keys(NSString *prefix) {
    inventory();
    return [[elements.allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH %@",prefix]] sortedArrayUsingSelector:@selector(compare:)];
}
static BOOL auditEnterText(NSString *ident, NSString *text) {
    inventory(); AXUIElementRef field = (__bridge AXUIElementRef)elements[ident];
    if (!field) { logEvent(@"textInput",@{@"id":ident,@"result":@"no field"}); return NO; }
    AXError rc = AXUIElementSetAttributeValue(field,kAXFocusedAttribute,kCFBooleanTrue);
    waitMS(180);
    BOOL focused = [attr(field, @"AXFocused") boolValue];
    BOOL front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == app.processIdentifier;
    if (!focused || !front || !CGPreflightPostEventAccess()) {
        logEvent(@"textInput",@{@"id":ident,@"focusStatus":@(rc),@"focused":@(focused),@"front":@(front),@"result":@"input unavailable"});
        return NO;
    }
    UniChar chars[256]; NSUInteger len = MIN(text.length,256); [text getCharacters:chars range:NSMakeRange(0,len)];
    for (int i=0;i<2;i++) {
        CGEventRef ev=CGEventCreateKeyboardEvent(NULL,0,i==0);
        CGEventKeyboardSetUnicodeString(ev,len,chars); CGEventPostToPid(app.processIdentifier,ev); CFRelease(ev);
    }
    waitMS(430);
    id rawObservation=attr(field,@"AXValue");
    NSString *fullObservation=[rawObservation isKindOfClass:NSString.class]?rawObservation:@"";
    NSString *readback=scalar(rawObservation); BOOL seen=[fullObservation containsString:text];
    logEvent(@"textInput",@{@"id":ident,@"readback":readback,@"fullLength":@(fullObservation.length),@"markerObserved":@(seen),@"method":@"targeted Unicode keyboard event (not IME)"});
    return seen;
}
static void scenarioTask(void) {
    if (!press(@"settings-nav-tasksArchive")) return;
    snap(@"tasks-start",YES);
    NSArray *initial=keys(@"task-board-editor-");
    if (!press(@"tasks-add")) return;
    NSMutableArray *newIds=[keys(@"task-board-editor-") mutableCopy]; [newIds removeObjectsInArray:initial];
    if (newIds.count!=1) {logEvent(@"taskCreate",@{@"newEditors":newIds,@"before":initial}); return;}
    NSString *editor=newIds[0], *token=[NSString stringWithFormat:@"巡检-A8-%d", getpid()];
    if (!auditEnterText(editor,token)) return;
    NSString *toggle=[editor stringByReplacingOccurrencesOfString:@"task-board-editor-" withString:@"task-board-toggle-"];
    press(toggle); snap(@"tasks-completed",NO);
    if (!auditEnterText(@"tasks-search",token)) return;
    NSArray *filtered=keys(@"task-board-editor-");
    if (!press(@"tasks-add")) return;
    NSArray *afterAdd=keys(@"task-board-editor-");
    snap(@"tasks-add-under-filter",YES);
    // Use a real section change so the displaced draft can be identified by its new UUID.
    press(@"main-nav-settings"); press(@"main-nav-library"); press(@"settings-nav-tasksArchive");
    inventory();
    AXUIElementRef search = (__bridge AXUIElementRef)elements[@"tasks-search"];
    if (search && scalar(attr(search,@"AXValue")).length) {
        AXError rc = AXUIElementSetAttributeValue(search,kAXValueAttribute,(__bridge CFTypeRef)@"");
        logEvent(@"clearSearch",@{@"axSetValue":@(rc)}); waitMS(350);
    }
    NSArray *cleared=keys(@"task-board-editor-");
    logEvent(@"taskFilterObservation",@{@"created":editor,@"filter":token,@"visibleBeforeAdd":filtered,@"visibleAfterAdd":afterAdd,@"visibleAfterReturnAndClear":cleared});
    snap(@"tasks-returned",NO);
}
// Fresh runner, before any Unicode injection: compare empty navigation with ordinary virtual-key input.
static BOOL cleanClick(NSString *ident) {
    inventory();
    id target = elements[ident];
    if(!target || !CGPreflightPostEventAccess())return NO;
    AXUIElementRef el=(__bridge AXUIElementRef)target;
    id pos=attr(el,@"AXPosition"),size=attr(el,@"AXSize");
    CGPoint p; CGSize s;
    if(!pos||!size||CFGetTypeID((__bridge CFTypeRef)pos)!=AXValueGetTypeID()||
       CFGetTypeID((__bridge CFTypeRef)size)!=AXValueGetTypeID()||
       !AXValueGetValue((__bridge AXValueRef)pos,kAXValueCGPointType,&p)||
       !AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&s))return NO;
    p.x+=s.width/2;p.y+=s.height/2;
    AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;
    AXError rc=AXUIElementCopyElementAtPosition(sys,p.x,p.y,&hit);CFRelease(sys);
    pid_t pid=0;
    if(hit)AXUIElementGetPid(hit,&pid);
    BOOL match=NO;
    id a=CFBridgingRelease(hit);
    for(int depth=0; a && depth<16; depth++,a=attr((__bridge AXUIElementRef)a,@"AXParent")){
        AXUIElementRef node=(__bridge AXUIElementRef)a;
        if(CFEqual(node,el)||[ident isEqual:attr(node,@"AXIdentifier")]){match=YES;break;}
    }
    logEvent(@"clean hit",@{@"id":ident,@"point":@[@(p.x),@(p.y)],@"pid":@(pid),@"match":@(match),@"ax":@(rc)});
    if(!match||pid!=app.processIdentifier)return NO;
    for(NSNumber *k in @[@(kCGEventMouseMoved),@(kCGEventLeftMouseDown),@(kCGEventLeftMouseUp)]){
        CGEventRef e=CGEventCreateMouseEvent(NULL,k.intValue,p,kCGMouseButtonLeft);
        if(!e)return NO;
        if(k.intValue!=kCGEventMouseMoved)CGEventSetIntegerValueField(e,kCGMouseEventClickState,1);
        CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(40);
    }
    waitMS(260);
    return YES;
}
static BOOL cleanReturn(NSString *stage) {
    if(!cleanClick(@"main-nav-modules")||!cleanClick(@"main-nav-library")||!cleanClick(@"settings-nav-memoArchive")){
        logEvent(@"clean control blocked",@{@"stage":stage});return NO;
    }
    snap([stage stringByAppendingString:@"-return"],YES);
    waitMS(700);snap([stage stringByAppendingString:@"-settled"],YES);
    return YES;
}
static BOOL ordinaryWord(NSString *ident) {
    if(!cleanClick(ident))return NO;
    inventory();AXUIElementRef el=(__bridge AXUIElementRef)elements[ident];
    NSArray *codes=@[@35,@15,@31,@11,@14]; // US 'probe', real keycodes, no Unicode payload
    for(NSNumber *c in codes){
        if(!el||![attr(el,@"AXFocused") boolValue]||NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=app.processIdentifier)return NO;
        for(int i=0;i<2;i++){
            CGEventRef e=CGEventCreateKeyboardEvent(NULL,c.unsignedShortValue,i==0);
            if(!e)return NO;
            CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(35);
        }
        logEvent(@"clean key",@{@"field":ident,@"keycode":c});
    }
    waitMS(350);id value=attr(el,@"AXValue");
    BOOL ok=[value isKindOfClass:NSString.class]&&[value containsString:@"probe"];
    logEvent(@"clean typed readback",@{@"field":ident,@"observed":@(ok),@"value":value?:@""});
    return ok;
}
static void freshSearchControl(void) {
    inventory();if(elements[@"product-permission-guidance-close"]&&!cleanClick(@"product-permission-guidance-close"))return;
    if(!cleanReturn(@"clean-no-input"))return;
    if(!ordinaryWord(@"notebook-editor-document"))return;
    snap(@"clean-editor-keycodes",YES);
    inventory();
    if(!elements[@"notebook-search"]&&!cleanClick(@"notebook-show-search"))return;
    if(!ordinaryWord(@"notebook-search"))return;
    snap(@"clean-search-keycodes",YES);
    cleanReturn(@"clean-after-keycodes");
}

static void runAX(void) {
    NSString *mod=@"com.holdsnow.nearpane.";
    for(NSString *suffix in @[@"memo",@"riftlet",@"files",@"lyrictile",@"tasks"]) {
        NSString *ident=[@"nearpane-domain-" stringByAppendingString:[mod stringByAppendingString:suffix]];
        inventory();
        if (!elements[ident]) press(@"nearpane-domain-more");
        if (press(ident)) {
            NSString *s=[@"domain-" stringByAppendingString:suffix]; snap(s,YES);
            press(ident); snap([s stringByAppendingString:@"-repeat"],NO);
        }
    }
    run(@"/usr/bin/open",@[app.bundleURL.path]); waitMS(1000); snap(@"reopened",YES);
    if (press(@"main-nav-settings")) {
        for(NSString *page in @[@"general",@"displays",@"dimensions",@"permissions",@"app"]) {
            if(press([@"settings-nav-" stringByAppendingString:page])) snap([@"settings-" stringByAppendingString:page],[page isEqual:@"dimensions"] || [page isEqual:@"permissions"]);
        }
    }
    if (press(@"main-nav-modules")) {
        snap(@"modules",YES);
        if ([out hasSuffix:@"/startup/setup"] && cleanClick(@"main-nav-settings")) {
            for (NSString *suffix in @[@"riftlet", @"files", @"lyrictile"]) {
                NSString *key=[@"main-module-nav-com.holdsnow.nearpane." stringByAppendingString:suffix];
                BOOL found=cleanClick(key);
                NSString *stage=[@"module-settings-entry-" stringByAppendingString:suffix];
                logEvent(@"module settings visit",@{@"entry":key,@"clickDispatched":@(found)});
                snap(stage,YES);
                cleanClick(@"main-nav-settings");
            }
            cleanClick(@"main-nav-modules");
        }
        for(NSString *suffix in @[@"tasks",@"files"]) {
            NSString *ident = [@"module-enabled-com.holdsnow.nearpane." stringByAppendingString:suffix];
            inventory();
            AXUIElementRef toggle=(__bridge AXUIElementRef)elements[ident];
            if(toggle && [scalar(attr(toggle,@"AXValue")) isEqual:@"0"]) {
                press(ident); waitMS(550); inventory();
                toggle=(__bridge AXUIElementRef)elements[ident];
                logEvent(@"moduleSwitch",@{@"id":ident,@"valueAfter":toggle ? scalar(attr(toggle,@"AXValue")) : @"control unavailable"});
            }
        }
        snap(@"modules-after-enable",NO);
    }
    if (press(@"main-nav-library")) {
        for(NSString *page in @[@"screenshotArchive",@"fileArchive",@"memoArchive"]) {
            NSString *identifier=[@"settings-nav-" stringByAppendingString:page];
            BOOL startupControl=[out hasSuffix:@"/startup/setup"] &&
                ([page isEqual:@"fileArchive"] || [page isEqual:@"memoArchive"]);
            BOOL opened=startupControl ? cleanClick(identifier) : press(identifier);
            if (opened) snap(page,YES);
        }
        inventory();
        if (elements[@"notebook-editor-document"] && auditEnterText(@"notebook-editor-document",@"云端巡检 A8")) {
            if (press(@"notebook-show-search") && auditEnterText(@"notebook-search",@"A8")) snap(@"memo-search",YES);
        }
        scenarioTask();
    }
}
int main(int argc,char **argv) { @autoreleasepool {
    out=NSProcessInfo.processInfo.environment[@"OUT"];
    NSString *path=[NSProcessInfo.processInfo.environment[@"APP"] stringByResolvingSymlinksInPath];
    NSString *logPath=[out stringByAppendingPathComponent:@"native-events.jsonl"];
    [NSFileManager.defaultManager createFileAtPath:logPath contents:nil attributes:nil];
    logFile=[NSFileHandle fileHandleForWritingAtPath:logPath];
    for(int i=0;i<20;i++){for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications){
        if([[p.bundleURL.path stringByResolvingSymlinksInPath] isEqual:path]) {app=p;break;}}
        if(app)break;waitMS(350);}
    if(!app){logEvent(@"launch",@{@"result":@"exact candidate not running",@"path":path});return 3;}
    root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1.0f);
    logEvent(@"environment",@{@"pid":@(app.processIdentifier),@"bundle":app.bundleIdentifier ?: @"",
        @"bundlePath":app.bundleURL.path,@"screenAccess":@(CGPreflightScreenCaptureAccess()),
        @"axAccess":@(AXIsProcessTrusted()),@"postEventAccess":@(CGPreflightPostEventAccess()),
        @"os":NSProcessInfo.processInfo.operatingSystemVersionString});
    snap(@"startup",YES);
    if(AXIsProcessTrusted()) {
        if([out hasSuffix:@"/startup/setup"]) freshSearchControl();
        runAX();
    }
    else {logEvent(@"coverage",@{@"blocked":@"AX is unavailable; native clicking, keyboard entry and control inspection not performed"});
        int rc=run(@"/usr/bin/open",@[app.bundleURL.path]); waitMS(1000);logEvent(@"reopen",@{@"exit":@(rc)});snap(@"reopened",YES);}
    BOOL hid=[app hide];waitMS(450);snap(@"hidden",NO);
    BOOL shown=[app unhide];int rc=run(@"/usr/bin/open",@[app.bundleURL.path]);waitMS(800);snap(@"restored",YES);
    logEvent(@"finish",@{@"hideRequest":@(hid),@"unhideRequest":@(shown),@"openExit":@(rc),@"appTerminated":@(app.terminated)});
    CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$tmp_dir/walk.m" -o "$tmp_dir/walk"
"$tmp_dir/walk"
