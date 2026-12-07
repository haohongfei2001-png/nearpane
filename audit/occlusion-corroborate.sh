#!/bin/bash
# Run on the disposable native runner with the unmodified 0.0.8 (128) engineering package.
# APP can already be running. OUT is an isolated directory for this scenario.
set -euo pipefail
: "${APP:?candidate .app required}"; : "${OUT:?evidence directory required}"
mkdir -p "$OUT"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
/usr/bin/shasum -a 256 "$APP/Contents/MacOS/NearpaneHost" > "$OUT/host-sha256.txt"
cat > "$work/probe.m" <<'OBJC'
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <unistd.h>
#import <math.h>
#import <Vision/Vision.h>

static NSString *out;
static AXUIElementRef root;
static pid_t host;
static NSMutableArray *setupEvents;
static NSMutableDictionary *report;
static NSString * const mainID=@"nearpane-main-window";
static NSString * const addID=@"tasks-add";
static id get(id e,NSString *attr) {
    if(!e)return nil; CFTypeRef v=NULL;
    if(AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e,(__bridge CFStringRef)attr,&v)!=kAXErrorSuccess || !v)return nil;
    return CFBridgingRelease(v);
}
static NSString *str(id e,NSString *attr) { id v=get(e,attr); return [v isKindOfClass:NSString.class]?v:@""; }
static CGRect frame(id e) {
    id p=get(e,@"AXPosition"),s=get(e,@"AXSize");CGPoint pos;CGSize size;
    if(!p||!s||CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID()||CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID())return CGRectNull;
    if(!AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&pos)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&size))return CGRectNull;
    return (CGRect){pos,size};
}
static NSArray *box(CGRect r){return CGRectIsNull(r)?@[]:@[@(r.origin.x),@(r.origin.y),@(r.size.width),@(r.size.height)];}
static void walk(id e,NSMutableArray *all,NSMutableSet *seen,int level) {
    if(!e||level>30||seen.count>=1200||[seen containsObject:e])return;
    [seen addObject:e];[all addObject:e];
    for(id child in get(e,@"AXChildren"))walk(child,all,seen,level+1);
}
static NSArray *nodes(id scope) {
    NSMutableArray *a=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
    if(scope)walk(scope,a,seen,0);
    else for(id w in get((__bridge id)root,@"AXWindows"))walk(w,a,seen,0);
    return a;
}
static id ident(NSString *wanted,id scope) {
    for(id e in nodes(scope))if([str(e,@"AXIdentifier") isEqual:wanted])return e;
    return nil;
}
static id mainWindow(void) {
    for(id w in get((__bridge id)root,@"AXWindows"))if([str(w,@"AXIdentifier") isEqual:mainID])return w;
    return nil;
}
static NSArray *tasks(void){
    id w=mainWindow();if(!w)return @[];
    NSMutableSet *items=[NSMutableSet new];
    for(id e in nodes(w)){NSString *s=str(e,@"AXIdentifier");if([s hasPrefix:@"task-board-editor-"])[items addObject:s];}
    return [[items allObjects] sortedArrayUsingSelector:@selector(compare:)];
}
static BOOL setupPress(NSString *key,id scope) {
    id n=ident(key,scope);if(!n)return NO;
    AXError err=AXUIElementPerformAction((__bridge AXUIElementRef)n,kAXPressAction);
    [setupEvents addObject:@{@"method":@"AXPress used only for setup navigation/module selection",@"id":key,@"status":@(err)}];
    usleep(550000);return err==kAXErrorSuccess;
}
static int run(NSString *exe,NSArray *args){
    NSTask *t=[NSTask new];t.executableURL=[NSURL fileURLWithPath:exe];t.arguments=args;
    if(![t launchAndReturnError:nil])return -1;[t waitUntilExit];return t.terminationStatus;
}
static void shot(NSString *name){
    if(CGPreflightScreenCaptureAccess())run(@"/usr/sbin/screencapture",@[@"-x",[out stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]]);
}
static NSMutableArray *windows(void){
    NSArray *list=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
    NSMutableArray *outwins=[NSMutableArray new]; for(NSDictionary *s in list){
        CGRect r;id bounds=s[(__bridge NSString*)kCGWindowBounds];
        if(!bounds||!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&r)||CGRectIsEmpty(r))continue;
        if([s[(__bridge NSString*)kCGWindowAlpha] doubleValue]<=0)continue;
        [outwins addObject:@{@"id":s[(__bridge NSString*)kCGWindowNumber]?:@0,@"pid":s[(__bridge NSString*)kCGWindowOwnerPID]?:@0,@"layer":s[(__bridge NSString*)kCGWindowLayer]?:@0,@"bounds":box(r)}];
    }return outwins;
}
static CGRect unbox(NSArray *b){return CGRectMake([b[0] doubleValue],[b[1] doubleValue],[b[2] doubleValue],[b[3] doubleValue]);}
static NSArray *hitPath(CGPoint p){
    AXUIElementRef sys=AXUIElementCreateSystemWide(), el=NULL;
    AXError err=AXUIElementCopyElementAtPosition(sys,p.x,p.y,&el);CFRelease(sys);
    NSMutableArray *chain=[NSMutableArray new];[chain addObject:@{@"queryStatus":@(err)}];
    if(err!=kAXErrorSuccess||!el)return chain;
    id node=CFBridgingRelease(el);
    for(int i=0;node&&i<16;i++){
        pid_t pid=0;AXUIElementGetPid((__bridge AXUIElementRef)node,&pid);
        [chain addObject:@{@"pid":@(pid),@"id":str(node,@"AXIdentifier"),@"role":str(node,@"AXRole"),@"description":str(node,@"AXDescription"),@"frame":box(frame(node))}];
        node=get(node,@"AXParent");
    }return chain;
}
static NSMutableDictionary *observeID(NSString *key){
    id w=mainWindow(),el=w?ident(key,w):nil;CGRect m=frame(w),c=frame(el);
    NSMutableDictionary *r=[@{@"mainFrame":box(m),@"buttonFrame":box(c),@"buttonID":el?str(el,@"AXIdentifier"):@"",@"existingEditors":tasks()} mutableCopy];
    if(CGRectIsNull(c)||CGRectIsNull(m))return r;
    CGPoint p=CGPointMake(CGRectGetMidX(c),CGRectGetMidY(c));r[@"center"]=@[@(p.x),@(p.y)];r[@"hitPath"]=hitPath(p);
    NSMutableArray *under=[NSMutableArray new];for(NSDictionary *win in windows()){
        CGRect b=unbox(win[@"bounds"]);
        if([win[@"pid"] intValue]==host&&[win[@"layer"] intValue]==0&&fabs(CGRectGetMinX(m)-b.origin.x)<=2&&fabs(CGRectGetMinY(m)-b.origin.y)<=2&&fabs(m.size.width-b.size.width)<=2&&fabs(m.size.height-b.size.height)<=2)r[@"mainWindowID"]=win[@"id"];
        if(CGRectContainsPoint(b,p))[under addObject:win];
    }
    r[@"windowsAtPointFrontToBack"]=under;r[@"frontWindow"]=under.firstObject?:@{};
    NSMutableArray *own=[NSMutableArray new];
    for(NSDictionary *win in under)if([win[@"pid"] intValue]==host)[own addObject:win];
    r[@"hostWindowsFrontToBack"]=own;r[@"frontHostWindow"]=own.firstObject?:@{};
    r[@"displayBounds"]=box(CGDisplayBounds(CGMainDisplayID()));r[@"pointOnDisplay"]=@(CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()),p));
    return r;
}
static NSMutableDictionary *observe(void){return observeID(addID);}
static BOOL hostHit(NSArray *chain) {
    return chain.count>1 && [chain[0][@"queryStatus"] intValue]==kAXErrorSuccess && [chain[1][@"pid"] intValue]==host;
}
static BOOL chainID(NSArray *chain,NSString *key){
    for(NSDictionary *e in chain)if([e[@"pid"] intValue]==host&&[e[@"id"] isEqual:key])return YES;
    return NO;
}
static BOOL layered(NSDictionary *r) {
    NSArray *chain=r[@"hitPath"];NSDictionary *w=r[@"frontHostWindow"];
    if(!hostHit(chain)||![r[@"pointOnDisplay"] boolValue]||!r[@"mainWindowID"]||![w[@"layer"] integerValue]||
       [w[@"id"] isEqual:r[@"mainWindowID"]]||chainID(chain,mainID))return NO;
    for(NSDictionary *e in chain)if([e[@"pid"] intValue]==host &&
       ([e[@"id"] hasPrefix:@"nearpane-domain-"]||[e[@"id"] isEqual:@"sidebar-module-scroll"]||[e[@"id"] isEqual:@"nearpane-lyrics-card"]||
        ([e[@"role"] isEqual:@"AXWindow"] && [e[@"frame"] isEqual:w[@"bounds"]])))return YES;
    return NO;
}
static BOOL exposed(NSDictionary *r) {
    NSArray *chain=r[@"hitPath"];
    return hostHit(chain)&&[r[@"pointOnDisplay"] boolValue]&&r[@"mainWindowID"]&&
        [r[@"frontHostWindow"][@"id"] isEqual:r[@"mainWindowID"]]&&
        (chainID(chain,r[@"buttonID"])||chainID(chain,mainID));
}
static BOOL hover(NSDictionary *r){
    NSArray *c=r[@"center"];if(c.count!=2||![r[@"pointOnDisplay"] boolValue])return NO;
    CGEventRef e=CGEventCreateMouseEvent(NULL,kCGEventMouseMoved,CGPointMake([c[0] doubleValue],[c[1] doubleValue]),kCGMouseButtonLeft);if(!e)return NO;
    CGEventPost(kCGHIDEventTap,e);CFRelease(e);usleep(320000);return YES;
}
static BOOL physicalClick(NSDictionary *r){
    NSArray *c=r[@"center"];if(!CGPreflightPostEventAccess()||c.count!=2||![r[@"pointOnDisplay"] boolValue])return NO;
    CGPoint p=CGPointMake([c[0] doubleValue],[c[1] doubleValue]);
    if(!hostHit(hitPath(p)))return NO; // Query again immediately before posting a global click.
    CGEventSourceRef source=CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if(!source)return NO;
    CGEventRef d=CGEventCreateMouseEvent(source,kCGEventLeftMouseDown,p,kCGMouseButtonLeft);
    CGEventRef u=CGEventCreateMouseEvent(source,kCGEventLeftMouseUp,p,kCGMouseButtonLeft);
    if(!d||!u){if(d)CFRelease(d);if(u)CFRelease(u);CFRelease(source);return NO;}
    CGEventSetIntegerValueField(d,kCGMouseEventClickState,1);CGEventSetIntegerValueField(u,kCGMouseEventClickState,1);
    CGEventPost(kCGHIDEventTap,d);usleep(75000);CGEventPost(kCGHIDEventTap,u);
    CFRelease(d);CFRelease(u);CFRelease(source);usleep(1250000);return YES;
}
// Read only the two guide strings (a native overlay sometimes is omitted from the AX tree).
static NSDictionary *readGuide(NSString *tag){
    NSString *name=[tag stringByAppendingString:@".png"];NSString *file=[out stringByAppendingPathComponent:name];
    if(!CGPreflightScreenCaptureAccess()||run(@"/usr/sbin/screencapture",@[@"-x",@"-D",@"1",file])!=0)return @{@"ocrOK":@NO};
    VNRecognizeTextRequest *request=[VNRecognizeTextRequest new];request.recognitionLevel=VNRequestTextRecognitionLevelAccurate;
    request.recognitionLanguages=@[@"zh-Hans",@"en-US"];request.usesLanguageCorrection=YES;
    VNImageRequestHandler *handler=[[VNImageRequestHandler alloc] initWithURL:[NSURL fileURLWithPath:file] options:@{}];
    NSError *error=nil;if(![handler performRequests:@[request] error:&error])return @{@"ocrOK":@NO,@"error":error.localizedDescription?:@""};
    BOOL heading=NO;NSArray *point=@[];CGRect screen=CGDisplayBounds(CGMainDisplayID()),main=frame(mainWindow());
    for(VNRecognizedTextObservation *obs in request.results){
        VNRecognizedText *result=[obs topCandidates:1].firstObject;NSString *t=[[result.string componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
        if(!t.length)continue;
        CGRect b=obs.boundingBox;CGPoint pt=CGPointMake(CGRectGetMinX(screen)+CGRectGetMidX(b)*screen.size.width,CGRectGetMinY(screen)+(1-CGRectGetMidY(b))*screen.size.height);
        if(!CGRectContainsPoint(main,pt) || pt.y>CGRectGetMinY(main)+CGRectGetHeight(main)*.5)continue;
        if([t containsString:@"需要的系统权限"]||[t containsString:@"需要的系統權限"]||[t containsString:@"授权后会自动更新"]||[t containsString:@"暂不授权也可以继续"])heading=YES;
        if([t isEqual:@"稍后"]||[t isEqual:@"稍後"])point=@[@(pt.x),@(pt.y)];
    }
    return @{@"ocrOK":@YES,@"guideHeading":@(heading),@"laterPoint":point,@"screenshot":name};
}
static id laterButton(void){
    id hit=ident(@"product-permission-guidance-close",nil);
    if(hit)return hit;
    for(id n in nodes(nil))if([str(n,@"AXRole") isEqual:@"AXButton"]&&
        ([str(n,@"AXTitle") isEqual:@"稍后"]||[str(n,@"AXDescription") isEqual:@"稍后"]))return n;
    return nil;
}
static BOOL dismissGuide(NSString *tag){
    NSDictionary *seen=readGuide([tag stringByAppendingString:@"-before"]);id button=laterButton();
    BOOL present=button||[seen[@"guideHeading"] boolValue]||[seen[@"laterPoint"] count];
    NSMutableDictionary *e=[@{@"stage":tag,@"guideBefore":seen,@"AXButton":@(button!=nil)} mutableCopy];
    [setupEvents addObject:e];
    if(!present){e[@"noGuideInOCRorAX"]=seen[@"ocrOK"]?:@NO;return [seen[@"ocrOK"] boolValue];}
    if(button){e[@"dismissAXStatus"]=@(AXUIElementPerformAction((__bridge AXUIElementRef)button,kAXPressAction));usleep(500000);}
    NSDictionary *post=button?readGuide([tag stringByAppendingString:@"-after-ax"]):seen;
    if(!button||[post[@"guideHeading"] boolValue]||[post[@"laterPoint"] count]||laterButton()){
        NSArray *pt=post[@"laterPoint"];if(pt.count!=2)pt=seen[@"laterPoint"];
        if(pt.count==2){
            NSArray *hit=hitPath(CGPointMake([pt[0] doubleValue],[pt[1] doubleValue]));e[@"laterHit"]=hit;
            if(hostHit(hit)&&!chainID(hit,@"sidebar-module-scroll")){
                e[@"dismissPointerPosted"]=@(physicalClick(@{@"center":pt,@"pointOnDisplay":@YES}));
            }
        }
    }
    NSDictionary *end=readGuide([tag stringByAppendingString:@"-after"]);
    // Inactive windows can consume the first mouse-down only to activate. Re-read the label first.
    if([end[@"guideHeading"] boolValue]&&[end[@"laterPoint"] count]==2){
        NSArray *pt=end[@"laterPoint"];NSArray *hit=hitPath(CGPointMake([pt[0] doubleValue],[pt[1] doubleValue]));
        if(hostHit(hit)&&!chainID(hit,@"sidebar-module-scroll")){
            e[@"secondVerifiedDismissPointerPosted"]=@(physicalClick(@{@"center":pt,@"pointOnDisplay":@YES}));
            end=readGuide([tag stringByAppendingString:@"-after-second"]);
        }
    }
    e[@"guideAfter"]=end;
    return [end[@"ocrOK"] boolValue]&&!laterButton()&&![end[@"guideHeading"] boolValue]&&![end[@"laterPoint"] count];
}
static BOOL navigatePhysically(NSString *key,NSString *tag){
    NSDictionary *witness=observeID(key);if(exposed(witness)&&hover(witness))witness=observeID(key);
    BOOL allowed=exposed(witness)&&chainID(witness[@"hitPath"],key);
    // When AX reports the hosting group instead of its child, retain the window match and verify the page.
    if(!allowed&&exposed(witness)&&chainID(witness[@"hitPath"],mainID))allowed=YES;
    BOOL posted=allowed&&physicalClick(witness);
    [setupEvents addObject:@{@"stage":tag,@"method":@"HID left-navigation click",@"control":key,@"posted":@(posted),@"before":witness}];
    return posted;
}
static AXError moveWindow(id w,CGPoint p) {
    AXValueRef value=AXValueCreate(kAXValueCGPointType,&p);
    AXError e=AXUIElementSetAttributeValue((__bridge AXUIElementRef)w,kAXPositionAttribute,value);
    CFRelease(value);usleep(700000);return e;
}
static int save(NSString *status,NSString *why){
    report[@"status"]=status;report[@"detail"]=why;report[@"setup"]=setupEvents;
    [[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil] writeToFile:[out stringByAppendingPathComponent:@"result.json"] atomically:YES];
    printf("occlusion: %s — %s\n",status.UTF8String,why.UTF8String);return 0;
}
int main(void){@autoreleasepool{
    NSDictionary *env=NSProcessInfo.processInfo.environment;out=env[@"OUT"];
    NSString *path=[env[@"APP"] stringByResolvingSymlinksInPath];NSBundle *bundle=[NSBundle bundleWithPath:path];
    setupEvents=[NSMutableArray new];NSString *source=[bundle objectForInfoDictionaryKey:@"NearpaneSourceRevision"]?:@"";
    report=[@{@"candidateSource":source,@"version":[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@"",@"build":[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]?:@"",@"bundle":bundle.bundleIdentifier?:@"",@"os":NSProcessInfo.processInfo.operatingSystemVersionString,@"ax":@(AXIsProcessTrusted()),@"postEvent":@(CGPreflightPostEventAccess()),@"screen":@(CGPreflightScreenCaptureAccess()),@"input":@"Global HID mouse down/up at live AX control center in both trials; no AXPress on tasks-add."} mutableCopy];
    if(![source isEqual:@"a1b712f2e72da91b042ff990adf2519bc446fd4c"]||![report[@"version"] isEqual:@"0.0.8"]||![report[@"build"] isEqual:@"128"])return save(@"NOT_RUN",@"Bundle revision / version did not match the engineering candidate.");
    if(!AXIsProcessTrusted()||!CGPreflightPostEventAccess())return save(@"NOT_RUN",@"AX or physical input authorization unavailable.");
    run(@"/usr/bin/open",@[path]);usleep(1600000);
    for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)if([[a.bundleURL.path stringByResolvingSymlinksInPath] isEqual:path]){host=a.processIdentifier;break;}
    if(!host)return save(@"NOT_RUN",@"Exact application process unavailable.");
    root=AXUIElementCreateApplication(host);AXUIElementSetMessagingTimeout(root,1);report[@"hostPID"]=@(host);
    if(!mainWindow()){run(@"/usr/bin/open",@[path]);usleep(900000);}
    id w=mainWindow();if(!w)return save(@"NOT_RUN",@"Retained management window unavailable.");
    if(!dismissGuide(@"initial-guide"))return save(@"NOT_RUN",@"Unable to verify that the initial permission guidance closed.");
    setupPress(@"main-nav-modules",w);
    for(NSString *domain in @[@"files",@"memo",@"tasks"]) {
        NSString *key=[@"module-enabled-com.holdsnow.nearpane." stringByAppendingString:domain];id toggle=ident(key,w);id v=get(toggle,@"AXValue");
        if(v&&[v respondsToSelector:@selector(boolValue)]&&![v boolValue])setupPress(key,w);
    }
    if(!dismissGuide(@"after-module-setup-guide"))return save(@"NOT_RUN",@"Permission guidance remained after module setup.");
    setupPress(@"main-nav-library",w);setupPress(@"settings-nav-tasksArchive",w);
    // Make the retained management window foreground through the left navigation prior to pointer trials.
    // A page change and return demonstrate actual event delivery independent of AXPress.
    navigatePhysically(@"main-nav-settings",@"left-settings");
    BOOL sawSettings=ident(@"settings-nav-general",mainWindow())!=nil;
    BOOL libraryClick=navigatePhysically(@"main-nav-library",@"left-library");
    BOOL sawLibrary=ident(@"settings-nav-tasksArchive",mainWindow())!=nil;
    BOOL taskNav=navigatePhysically(@"settings-nav-tasksArchive",@"left-tasks");
    report[@"leftNavigationControl"]=@{@"settingsObserved":@(sawSettings),@"libraryClick":@(libraryClick),@"libraryObserved":@(sawLibrary),@"taskNavClick":@(taskNav),@"taskAddObserved":@(ident(addID,mainWindow())!=nil)};
    if(!ident(addID,mainWindow())){setupPress(@"main-nav-library",w);setupPress(@"settings-nav-tasksArchive",w);}
    if(!dismissGuide(@"tasks-ready-guide"))return save(@"NOT_RUN",@"Permission guidance remained over the target workflow.");
    if(!ident(addID,w)){shot(@"no-tasks-control");return save(@"NOT_RUN",@"Tasks warehouse add control unavailable.");}
    if(str(ident(@"tasks-search",w),@"AXValue").length)return save(@"NOT_RUN",@"A search filter is active.");
    NSDictionary *before=observe();
    if(!layered(before)){
        // Open a real workspace through the actual board; leave any preference order intact.
        if(!ident(@"nearpane-domain-com.holdsnow.nearpane.memo",nil))setupPress(@"nearpane-domain-more",nil);
        if(!ident(@"notebook-editor-document",nil))setupPress(@"nearpane-domain-com.holdsnow.nearpane.memo",nil);
        before=observe();
    }
    if(!layered(before)){
        if(!ident(@"nearpane-domain-overflow-board",nil))setupPress(@"nearpane-domain-more",nil);
        before=observe();
    }
    if(layered(before)&&hover(before))before=observe();
    report[@"coveredBefore"]=before;shot(@"covered-before");
    if(!layered(before))return save(@"NOT_RUN",@"No foreground Nearpane panel at the task add button after hover. No target click made.");
    BOOL first=physicalClick(before);NSDictionary *after=observe();report[@"coveredAfter"]=after;report[@"coveredClickPosted"]=@(first);shot(@"covered-after");
    w=mainWindow();if(!w||!ident(addID,w))return save(@"INCONCLUSIVE",@"After the physical input, the original warehouse controls were no longer present.");
    CGRect original=frame(w);if(CGRectIsNull(original))return save(@"INCONCLUSIVE",@"Original window frame unavailable for control.");
    CGRect layer=unbox(before[@"frontHostWindow"][@"bounds"]);NSArray *center=before[@"center"];
    CGFloat delta=CGRectGetMaxY(layer)-[center[1] doubleValue]+65;
    CGPoint pos=original.origin;pos.y+=MAX(110,delta);
    AXError move=moveWindow(w,pos);report[@"controlMoveStatus"]=@(move);
    NSDictionary *control=observe();
    if(!exposed(control)){
        // A horizontally translated copy of the same layout provides a second geometric control.
        pos=original.origin;pos.x-=MAX(130,[center[0] doubleValue]-CGRectGetMinX(layer)+72);moveWindow(w,pos);control=observe();
    }
    if(exposed(control)&&hover(control))control=observe();
    report[@"exposedBefore"]=control;shot(@"exposed-before");
    BOOL validControl=exposed(control)&&[before[@"mainWindowID"] isEqual:control[@"mainWindowID"]];
    BOOL second=validControl&&physicalClick(control);NSDictionary *end=observe();report[@"exposedClickPosted"]=@(second);report[@"exposedAfter"]=end;shot(@"exposed-after");
    moveWindow(w,original.origin);
    BOOL hitButton=NO;for(NSDictionary *h in control[@"hitPath"])if([h[@"id"] isEqual:addID])hitButton=YES;
    BOOL coveredHitButton=NO;for(NSDictionary *h in before[@"hitPath"])if([h[@"id"] isEqual:addID])coveredHitButton=YES;
    NSArray *start=before[@"existingEditors"],*a=after[@"existingEditors"],*b=control[@"existingEditors"],*finish=end[@"existingEditors"];
    NSMutableSet *created=[NSMutableSet setWithArray:finish];[created minusSet:[NSSet setWithArray:b]];
    BOOL baseline=[start isEqual:a]&&[a isEqual:b];BOOL growth=created.count==1&&finish.count==b.count+1;
    report[@"exposedAXHitIncludesAdd"]=@(hitButton);report[@"coveredAXHitIncludesAdd"]=@(coveredHitButton);report[@"newTaskEditors"]=created.allObjects;
    BOOL confirmed=first&&second&&baseline&&growth&&validControl;
    return save(confirmed?@"CONFIRMED":@"INCONCLUSIVE",confirmed?@"Same app and management window: overlaid physical click did not create a task; the exposed physical click created exactly one new editor.":@"The required paired physical-click, window identity, and task count postconditions did not all hold.");
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices -framework Vision "$work/probe.m" -o "$work/probe"
"$work/probe"
