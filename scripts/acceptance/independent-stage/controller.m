// Real cross-process acceptance using the shipping Spaces candidate ABI.
// Each write targets one of three windows created by this run's two fixture apps.
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <ColorSync/ColorSync.h>
#import <libproc.h>
#import <sys/sysctl.h>
#import <unistd.h>
#import <dlfcn.h>
#import <math.h>
#import <errno.h>
#import "nearpane_window_engine.h"
#import "nearpane_spaces_worker.h"
#import "platform.h"

// The candidate is deliberately distinct from np_engine_create_qualified.
extern uint32_t np_engine_create_spaces_candidate(uint64_t *handle);
static NSMutableArray *timeline;
static NSMutableDictionary *checks;
static NSString *outDirectory, *runNonce;
static uint64_t engine, epoch;
static int connection;
static NPStageDesktop home;
static NSUUID *generation;
static NSMutableArray<NSMutableDictionary *> *targets;
static NSUInteger writeCount, setupAXWrites, fixtureFocusCommands;
static BOOL lastRequestFinished;
static void (^yellowPollHeartbeat)(void);

static void pump(double seconds) {
    if(NSThread.isMainThread)[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    else [NSThread sleepForTimeInterval:seconds];
}
static NSRunningApplication *frontmostApplication(void) {
    if(NSThread.isMainThread)return NSWorkspace.sharedWorkspace.frontmostApplication;
    __block NSRunningApplication *application=nil;
    dispatch_sync(dispatch_get_main_queue(), ^{ application=NSWorkspace.sharedWorkspace.frontmostApplication; });
    return application;
}
static uint64_t birth(int32_t pid) {
    struct proc_bsdinfo p={0};
    return pid>1 && proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&p,sizeof(p))==sizeof(p) && p.pbi_uid==getuid()
        ? p.pbi_start_tvsec*1000000+p.pbi_start_tvusec : 0;
}
static void emit(NSDictionary *row) {
    NSMutableDictionary *record=[row mutableCopy];record[@"uptime"]=@(NSProcessInfo.processInfo.systemUptime);
    [timeline addObject:record];
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:NULL];
    if(data){fwrite(data.bytes,1,data.length,stdout);puts("");fflush(stdout);}
}
static NSDictionary *readJSON(NSString *path) {
    NSData *data=[NSData dataWithContentsOfFile:path];id obj=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
    return [obj isKindOfClass:NSDictionary.class]?obj:nil;
}
static NSArray<NSNumber *> *allSpaces(void) {
    uint64_t ids[2048];int n=np_stage_checked_inventory(connection,ids,2048);
    if(n<=0)return nil;NSMutableArray *rows=[NSMutableArray array];for(int i=0;i<n;i++)[rows addObject:@(ids[i])];
    return [rows sortedArrayUsingSelector:@selector(compare:)];
}
static NSArray *managedDesktopTopology(void) {
    NPStageDesktop desktops[512];int count=np_stage_desktops(connection,desktops,512);
    if(count<=0||count>512)return nil;
    NSMutableDictionary *displays=[NSMutableDictionary dictionary];NSMutableSet *numbers=[NSMutableSet set];
    uint8_t emptyUUID[16]={0};
    for(int i=0;i<count;i++) {
        NPStageDesktop *row=&desktops[i];NSString *display=[[NSUUID alloc]initWithUUIDBytes:row->display].UUIDString;
        if(!row->id||[numbers containsObject:@(row->id)])return nil;
        [numbers addObject:@(row->id)];
        if(!displays[display])displays[display]=[NSMutableArray array];
        id uuid=memcmp(row->uuid,emptyUUID,16)?[[NSUUID alloc]initWithUUIDBytes:row->uuid].UUIDString:NSNull.null;
        [displays[display] addObject:@{@"id":@(row->id),@"kind":@(row->kind),@"current":@(row->current),@"uuid":uuid}];
    }
    NSMutableArray *result=[NSMutableArray array];
    for(NSString *display in [[displays allKeys] sortedArrayUsingSelector:@selector(compare:)])
        [result addObject:@{@"display":display,@"spaces":displays[display]}];
    return result;
}
static BOOL ownerMatches(NSDictionary *target) {
    int32_t pid=[target[@"pid"] intValue];
    char path[PROC_PIDPATHINFO_MAXSIZE]={0};
    return pid!=getpid() && birth(pid)==[target[@"birth"] unsignedLongLongValue] &&
        proc_pidpath(pid,path,sizeof(path))>0 && [@(path) isEqual:target[@"executable"]];
}
static NSDictionary *observe(NSDictionary *target,uint64_t expected,BOOL visible) {
    uint32_t n=[target[@"number"] unsignedIntValue];uint64_t spaces[128],members[8192];NPStageWindow cg={0};
    int count=np_stage_membership(connection,n,spaces,128), occupantCount=np_stage_occupants(connection,expected,members,8192);
    BOOL contains=NO;for(int i=0;i<occupantCount;i++)if(members[i]==n)contains=YES;
    int read=np_stage_window(n,&cg);NSArray *frame=target[@"frame"];BOOL geometry=read==1;
    for(NSUInteger i=0;i<4;i++)geometry=geometry&&fabs(cg.rect[i]-[frame[i] doubleValue])<=1;
    BOOL verified=ownerMatches(target)&&read==1&&cg.pid==[target[@"pid"] intValue]&&
        cg.birth==[target[@"birth"] unsignedLongLongValue]&&cg.layer_zero==1&&cg.onboard==(uint32_t)visible&&
        count==1&&spaces[0]==expected&&contains&&geometry;
    return @{@"number":@(n),@"pid":target[@"pid"],@"birth":target[@"birth"],@"expectedSpace":@(expected),
        @"windowSpaceCount":@(count),@"windowSpace":count==1?@(spaces[0]):NSNull.null,@"spaceContainsWindow":@(contains),
        @"expectedFrame":frame,@"observedFrame":read==1?@[@(cg.rect[0]),@(cg.rect[1]),@(cg.rect[2]),@(cg.rect[3])]:NSNull.null,
        @"onScreen":read==1?@(cg.onboard):NSNull.null,@"expectedOnScreen":@(visible),@"geometryPreserved":@(geometry),
        @"foreignProcess":[NSNumber numberWithBool:[target[@"pid"] intValue]!=getpid()],@"identityMatches":@(ownerMatches(target)),@"verified":@(verified)};
}
static BOOL verify(NSDictionary *target,uint64_t space,BOOL visible,NSString *phase) {
    unsigned consecutive=0;double end=NSProcessInfo.processInfo.systemUptime+2.5;NSDictionary *row=nil;
    do { row=observe(target,space,visible);consecutive=[row[@"verified"] boolValue]?consecutive+1:0;
        if(consecutive==2)break;pump(.035);
    } while(NSProcessInfo.processInfo.systemUptime<end);
    emit(@{@"event":@"independentReadback",@"phase":phase,@"observations":@(consecutive),@"read":row?:@{}});
    return consecutive==2;
}
static BOOL witnessedRequestBefore(NPRequest *r,uint32_t operation,NSString *phase,NPReceipt *result,double deadline,
                                  NPRequest *peer,const uint32_t *originalInput) {
    r->operation=operation;r->epoch=epoch;[NSUUID.UUID getUUIDBytes:r->intent];uint64_t ticket=0;
    uint32_t submitted=NP_INVALID,polled=NP_INVALID;
    if(peer && originalInput && operation==NP_HIDE_MINIMIZED) {
        memcpy(peer->intent,r->intent,sizeof(peer->intent));
        submitted=peer->operation==NP_READBACK
            ? np_engine_submit_minimized_with_sibling(engine,r,peer,originalInput,&ticket)
            : np_engine_submit_minimized_with_held_peer(engine,r,peer,originalInput,&ticket);
    } else if(originalInput && operation==NP_HIDE_MINIMIZED) {
        submitted=np_engine_submit_minimized_with_original_input(engine,r,originalInput,&ticket);
    } else if(!originalInput && !peer) { submitted=np_engine_submit(engine,r,&ticket); }
    *result=(NPReceipt){.size=sizeof(*result),.version=NP_ENGINE_ABI};
    double started=NSProcessInfo.processInfo.systemUptime,end=MIN(started+7,deadline);
    NPMinimizedHandoffEndpoint endpoint={0};
    if(submitted==NP_OK)do {
        polled=originalInput && operation==NP_HIDE_MINIMIZED
            ? np_engine_poll_minimized_handoff(engine,ticket,r,result,&endpoint) : np_engine_poll(engine,ticket,result);
        if(polled==NP_PENDING){if(yellowPollHeartbeat)yellowPollHeartbeat();pump(.005);}
    }while(polled==NP_PENDING&&NSProcessInfo.processInfo.systemUptime<end);
    lastRequestFinished=submitted==NP_OK&&polled==NP_OK;
    BOOL passed=lastRequestFinished&&result->status==NP_PASS;
    emit(@{@"event":@"engineReceipt",@"phase":phase,@"operation":@(operation),@"submit":@(submitted),@"poll":@(polled),
        @"ticket":@(ticket),@"intent":[[NSUUID alloc] initWithUUIDBytes:r->intent].UUIDString,
        @"originalInputBound":@(originalInput!=NULL),@"peerWindow":peer?@(peer->window):NSNull.null,
        @"handoffEndpoint":@{@"kind":@(endpoint.kind),@"pid":@(endpoint.pid),@"birth":@(endpoint.birth),@"number":@(endpoint.number)},
        @"status":@(result->status),@"detail":@(result->detail),@"flags":@(result->flags),@"owned":@(result->owned),
        @"nativeSpace":@(result->native_id),@"seconds":@(NSProcessInfo.processInfo.systemUptime-started),@"verified":@(passed)});
    return passed;
}
static BOOL requestBefore(NPRequest *r,uint32_t operation,NSString *phase,NPReceipt *result,double deadline) {
    return witnessedRequestBefore(r,operation,phase,result,deadline,NULL,NULL);
}
static BOOL request(NPRequest *r,uint32_t operation,NSString *phase,NPReceipt *result) {
    return requestBefore(r,operation,phase,result,INFINITY);
}
static NPRequest windowRequest(NSDictionary *target) {
    NPRequest r={.size=sizeof(r),.version=NP_ENGINE_ABI,.backend=NP_SPACES,.timeout_ms=4000,
        .pid=[target[@"pid"] intValue],.birth=[target[@"birth"] unsignedLongLongValue],
        .window=[target[@"number"] unsignedIntValue],.native_id=home.id,.epoch=epoch};
    [generation getUUIDBytes:r.generation];
    NSUUID *group=[[NSUUID alloc] initWithUUIDString:target[@"group"]];[group getUUIDBytes:r.group];
    NSUUID *member=[[NSUUID alloc] initWithUUIDString:target[@"member"]];[member getUUIDBytes:r.member];
    NSUUID *lifetime=[[NSUUID alloc] initWithUUIDString:target[@"lifetime"]];[lifetime getUUIDBytes:r.lifetime];
    memcpy(r.display,home.display,16);memcpy(r.native_space,home.uuid,16);
    NSArray *f=target[@"frame"];r.frame=(NPRect){[f[0] doubleValue],[f[1] doubleValue],[f[2] doubleValue],[f[3] doubleValue]};
    return r;
}
static BOOL hideOperationWithWitness(NSMutableDictionary *target,NSString *phase,uint32_t operation,
                                     NPRequest *peer,const uint32_t *originalInput,NPReceipt *observed) {
    if([target[@"hidden"] boolValue])return YES;
    if(!ownerMatches(target))return NO;
    NPRequest r=windowRequest(target);NPReceipt receipt;writeCount++;
    BOOL accepted=witnessedRequestBefore(&r,operation,phase,&receipt,INFINITY,peer,originalInput);
    if(observed)*observed=receipt;
    // Keep the attempted target even after an uncertain receipt; cleanup reads actual membership.
    target[@"attempted"]=@YES;
    if(receipt.native_id && receipt.native_id!=home.id)target[@"parking"]=@(receipt.native_id);
    BOOL verified=accepted&&receipt.native_id!=home.id&&receipt.native_id&&verify(target,receipt.native_id,NO,phase);
    target[@"hidden"]=@(verified);return verified;
}
static BOOL hideOperation(NSMutableDictionary *target,NSString *phase,uint32_t operation) {
    return hideOperationWithWitness(target,phase,operation,NULL,NULL,NULL);
}
static BOOL hide(NSMutableDictionary *target,NSString *phase) { return hideOperation(target,phase,NP_HIDE); }
static BOOL show(NSMutableDictionary *target,NSString *phase) {
    if(!ownerMatches(target))return NO;
    NPRequest r=windowRequest(target);NPReceipt receipt;writeCount++;
    BOOL accepted=request(&r,NP_RESTORE,phase,&receipt);
    BOOL verified=accepted&&verify(target,home.id,YES,phase);
    if(verified){target[@"hidden"]=@NO;target[@"attempted"]=@NO;}return verified;
}
static BOOL scopedOwnerCommand(NSDictionary *target,NSString *action,NSDictionary *splitExit) {
    NSString *directory=target[@"directory"];
    NSDictionary *before=readJSON([directory stringByAppendingPathComponent:@"state.json"]);
    NSInteger sequence=[before[@"commandSequence"] integerValue]+1;
    NSMutableDictionary *cmd=[@{@"nonce":runNonce,@"sequence":@(sequence),@"index":target[@"index"],@"action":action} mutableCopy];
    if(splitExit)cmd[@"splitExit"]=splitExit;
    NSData *data=[NSJSONSerialization dataWithJSONObject:cmd options:0 error:NULL];
    if(![data writeToFile:[directory stringByAppendingPathComponent:@"command.json"] options:NSDataWritingAtomic error:NULL])return NO;
    double end=NSProcessInfo.processInfo.systemUptime+3;
    while(NSProcessInfo.processInfo.systemUptime<end){pump(.04);NSDictionary *state=readJSON([directory stringByAppendingPathComponent:@"state.json"]);
        if([state[@"nonce"] isEqual:runNonce]&&[state[@"commandSequence"] integerValue]==sequence)return YES;}
    return NO;
}
static BOOL ownerCommand(NSDictionary *target,NSString *action) {
    return scopedOwnerCommand(target,action,nil);
}
static NSArray *splitHIDCounts(void) {
    uint32_t counts[5];np_stage_input_counts(counts);return @[@(counts[0]),@(counts[1]),@(counts[2]),@(counts[3]),@(counts[4])];
}
static BOOL exitOriginalSplitSibling(NSDictionary *target,NSDictionary *source,NSArray *counts) {
    if(![counts isEqual:splitHIDCounts()])return NO;
    return scopedOwnerCommand(target,@"exitSplitSibling",@{@"pid":target[@"pid"],@"birth":target[@"birth"],
        @"number":target[@"number"],@"source":source[@"number"],@"requireActiveSpace":@YES,@"deadline":@(NSProcessInfo.processInfo.systemUptime+1),
        @"input":counts});
}
static BOOL ownerState(NSDictionary *target,NSString *field,BOOL wanted) {
    NSDictionary *state=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    NSArray *rows=state[@"windows"];NSUInteger i=[target[@"index"] unsignedIntegerValue];
    return [state[@"nonce"] isEqual:runNonce]&&i<rows.count&&[rows[i][@"number"] isEqual:target[@"number"]]&&[rows[i][field] boolValue]==wanted;
}
static BOOL waitOwnerState(NSDictionary *target,NSString *field,BOOL wanted) {
    double end=NSProcessInfo.processInfo.systemUptime+3;unsigned n=0;
    do{n=ownerState(target,field,wanted)?n+1:0;if(n==2)return YES;pump(.035);}while(NSProcessInfo.processInfo.systemUptime<end);
    return NO;
}
static NSDictionary *foregroundFocusSample(NSDictionary *target) {
    typedef AXError (*WindowNumber)(AXUIElementRef, CGWindowID *);
    WindowNumber numberReader=(WindowNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
    pid_t pid=frontmostApplication().processIdentifier;
    uint64_t started=birth(pid);
    BOOL expectedOwner=pid==[target[@"pid"] intValue] && started==[target[@"birth"] unsignedLongLongValue];
    AXUIElementRef application=expectedOwner?AXUIElementCreateApplication(pid):NULL;
    CFTypeRef window=NULL,frontmost=NULL;pid_t windowPID=0;CGWindowID number=0;
    AXError windowResult=kAXErrorFailure,numberResult=kAXErrorFailure,pidResult=kAXErrorFailure,frontmostResult=kAXErrorFailure;
    if(application) {
        AXUIElementSetMessagingTimeout(application,.1);
        frontmostResult=AXUIElementCopyAttributeValue(application,kAXFrontmostAttribute,&frontmost);
        windowResult=AXUIElementCopyAttributeValue(application,kAXFocusedWindowAttribute,&window);
        if(windowResult==kAXErrorSuccess && window && CFGetTypeID(window)==AXUIElementGetTypeID() && numberReader) {
            pidResult=AXUIElementGetPid((AXUIElementRef)window,&windowPID);
            numberResult=numberReader((AXUIElementRef)window,&number);
        }
    }
    BOOL stableOwner=expectedOwner && frontmostApplication().processIdentifier==pid && birth(pid)==started;
    BOOL pidMatches=pidResult==kAXErrorSuccess && windowPID==pid;
    BOOL windowMatches=numberResult==kAXErrorSuccess && number==[target[@"number"] unsignedIntValue];
    BOOL frontmostTrue=frontmostResult==kAXErrorSuccess && frontmost && CFGetTypeID(frontmost)==CFBooleanGetTypeID() && CFBooleanGetValue(frontmost);
    // The stable foreground process and exact AX window are always required.
    // If AXFrontmost is implemented it must agree; unsupported is recorded
    // separately and is never reported as an affirmative AXFrontmost result.
    BOOL frontmostCompatible=frontmostTrue || frontmostResult==kAXErrorAttributeUnsupported;
    NSDictionary *sample=@{@"uptime":@(NSProcessInfo.processInfo.systemUptime),@"stableForegroundOwner":@(stableOwner),
        @"windowRead":@(windowResult),@"windowNumberRead":@(numberResult),@"pidMatches":@(pidMatches),
        @"frontmostRead":@(frontmostResult),@"frontmostTrue":@(frontmostTrue),@"windowMatches":@(windowMatches),
        @"verified":[NSNumber numberWithBool:stableOwner&&pidMatches&&windowMatches&&frontmostCompatible]};
    if(frontmost)CFRelease(frontmost);if(window)CFRelease(window);if(application)CFRelease(application);
    return sample;
}
static BOOL waitFocusedFixture(NSDictionary *target) {
    NSMutableArray *confirmed=[NSMutableArray array];NSDictionary *last=nil;
    double end=NSProcessInfo.processInfo.systemUptime+3;
    do {
        last=foregroundFocusSample(target);
        if([last[@"verified"] boolValue])[confirmed addObject:last];else [confirmed removeAllObjects];
        if(confirmed.count==2)break;
        pump(.05);
    } while(NSProcessInfo.processInfo.systemUptime<end);
    emit(@{@"event":@"controlledForegroundFocusReadback",@"observations":confirmed.count?confirmed:@[last?:@{}],
        @"verified":[NSNumber numberWithBool:confirmed.count==2]});
    return confirmed.count==2;
}
static AXUIElementRef copyFixtureAXWindow(AXUIElementRef app,NSDictionary *target) CF_RETURNS_RETAINED;
static AXUIElementRef copyFixtureAXWindow(AXUIElementRef app,NSDictionary *target) {
    typedef AXError (*WindowNumber)(AXUIElementRef,CGWindowID *);
    WindowNumber numberReader=(WindowNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
    CFTypeRef windows=NULL;AXUIElementRef found=NULL;BOOL complete=numberReader!=NULL;
    if(!app||AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&windows)!=kAXErrorSuccess||!windows||
       CFGetTypeID(windows)!=CFArrayGetTypeID()||CFArrayGetCount((CFArrayRef)windows)>32)complete=NO;
    if(complete)for(id item in (__bridge NSArray *)windows) {
        AXUIElementRef element=(__bridge AXUIElementRef)item;pid_t pid=0;CGWindowID number=0;
        if(CFGetTypeID(element)!=AXUIElementGetTypeID()||AXUIElementGetPid(element,&pid)!=kAXErrorSuccess||
           pid!=[target[@"pid"] intValue]||numberReader(element,&number)!=kAXErrorSuccess){complete=NO;break;}
        if(number==[target[@"number"] unsignedIntValue]){if(found){complete=NO;break;}found=element;}
    }
    if(complete&&found)CFRetain(found);else found=NULL;
    if(windows)CFRelease(windows);return found;
}
static BOOL fixtureConsoleAvailable(void) {
    CFDictionaryRef session=CGSessionCopyCurrentDictionary();if(!session)return NO;
    NSDictionary *fields=(__bridge NSDictionary *)session;
    id uid=fields[(__bridge NSString *)kCGSessionUserIDKey];
    id console=fields[(__bridge NSString *)kCGSessionOnConsoleKey],login=fields[(__bridge NSString *)kCGSessionLoginDoneKey];
    id locked=fields[@"CGSSessionScreenIsLocked"];
    BOOL available=[uid isKindOfClass:NSNumber.class]&&[uid unsignedIntValue]==getuid()&&
        console&&CFEqual((__bridge CFTypeRef)console,kCFBooleanTrue)&&login&&CFEqual((__bridge CFTypeRef)login,kCFBooleanTrue)&&
        (!locked||CFEqual((__bridge CFTypeRef)locked,kCFBooleanFalse));
    CFRelease(session);return available;
}
static BOOL fixtureFocusWritePermitted(NSDictionary *target,AXUIElementRef app,AXUIElementRef window,
                                      int32_t origin,uint64_t originBirth) {
    NSDictionary *state=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    NSArray *rows=state[@"windows"];NSUInteger index=[target[@"index"] unsignedIntegerValue];
    NSString *bundle=state[@"bundle"];
    BOOL scoped=ownerMatches(target)&&[state[@"nonce"] isEqual:runNonce]&&[state[@"pid"] isEqual:target[@"pid"]]&&
       [state[@"birth"] isEqual:target[@"birth"]]&&
       [@[@"com.holdsnow.stage-engine-fixture-a",@"com.holdsnow.stage-engine-fixture-b"] containsObject:bundle?:@""]&&
       [rows isKindOfClass:NSArray.class]&&index<rows.count&&[rows[index][@"number"] isEqual:target[@"number"]];
    BOOL physical=scoped&&[observe(target,home.id,YES)[@"verified"] boolValue],console=fixtureConsoleAvailable();
    int32_t front=frontmostApplication().processIdentifier;
    BOOL foreground=(front==origin&&birth(front)==originBirth)||
         (front==[target[@"pid"] intValue]&&birth(front)==[target[@"birth"] unsignedLongLongValue]);
    if(!scoped||!physical||!console||!foreground) {
        emit(@{@"event":@"fixtureFocusAXGuard",@"nonceProcessWindowBound":@(scoped),@"originalHomeVisible":@(physical),
            @"consoleAvailable":@(console),@"foregroundUninterrupted":@(foreground)});return NO;
    }
    AXUIElementRef current=copyFixtureAXWindow(app,target);CFTypeRef title=NULL,minimized=NULL,fullScreen=NULL;
    NSString *expected=[NSString stringWithFormat:@"Nearpane Fixture %@ %@ %@",runNonce.lowercaseString,bundle,target[@"index"]];
    AXError titleRead=AXUIElementCopyAttributeValue(window,kAXTitleAttribute,&title);
    AXError minimizedRead=AXUIElementCopyAttributeValue(window,kAXMinimizedAttribute,&minimized);
    AXError fullScreenRead=AXUIElementCopyAttributeValue(window,CFSTR("AXFullScreen"),&fullScreen);
    BOOL same=current&&CFEqual(current,window);
    BOOL titleMatches=titleRead==kAXErrorSuccess&&title&&CFGetTypeID(title)==CFStringGetTypeID()&&[(__bridge NSString *)title isEqual:expected];
    BOOL notMinimized=minimizedRead==kAXErrorSuccess&&minimized&&CFEqual(minimized,kCFBooleanFalse);
    BOOL notFullScreen=fullScreenRead==kAXErrorSuccess&&fullScreen&&CFEqual(fullScreen,kCFBooleanFalse);
    BOOL valid=same&&titleMatches&&notMinimized&&notFullScreen;
    if(!valid)emit(@{@"event":@"fixtureFocusAXGuard",@"retainedExactAXWindow":@NO,
        @"enumeratedTargetFound":[NSNumber numberWithBool:current!=NULL],@"retainedObjectEqual":@(same),
        @"titleRead":@(titleRead),@"titleMatches":@(titleMatches),@"minimizedRead":@(minimizedRead),
        @"notMinimized":@(notMinimized),@"fullScreenRead":@(fullScreenRead),@"notFullScreen":@(notFullScreen)});
    if(current)CFRelease(current);if(title)CFRelease(title);if(minimized)CFRelease(minimized);if(fullScreen)CFRelease(fullScreen);
    return valid&&ownerMatches(target);
}
static BOOL waitRetainedFixtureFocus(NSDictionary *target,AXUIElementRef app,AXUIElementRef original) {
    typedef AXError (*WindowNumber)(AXUIElementRef,CGWindowID *);
    WindowNumber numberReader=(WindowNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
    NSMutableArray *confirmed=[NSMutableArray array];NSDictionary *last=nil;
    double end=NSProcessInfo.processInfo.systemUptime+3;
    do {
        CFTypeRef focused=NULL;pid_t owner=0;CGWindowID number=0;
        AXError focusedRead=AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&focused);
        AXError ownerRead=AXUIElementGetPid(original,&owner);
        AXError numberRead=numberReader?numberReader(original,&number):kAXErrorNotImplemented;
        BOOL retained=focusedRead==kAXErrorSuccess&&focused&&CFGetTypeID(focused)==AXUIElementGetTypeID()&&CFEqual(focused,original);
        BOOL originalIdentity=ownerRead==kAXErrorSuccess&&owner==[target[@"pid"] intValue]&&
            numberRead==kAXErrorSuccess&&number==[target[@"number"] unsignedIntValue]&&ownerMatches(target);
        BOOL ownerKey=ownerState(target,@"key",YES),physical=[observe(target,home.id,YES)[@"verified"] boolValue];
        NSDictionary *system=foregroundFocusSample(target);
        BOOL good=retained&&originalIdentity&&ownerKey&&physical&&[system[@"verified"] boolValue];
        last=@{@"retainedObjectFocused":@(retained),@"focusedRead":@(focusedRead),@"originalPIDRead":@(ownerRead),
            @"originalNumberRead":@(numberRead),@"originalIdentity":@(originalIdentity),@"ownerKey":@(ownerKey),
            @"originalHomeVisible":@(physical),@"systemFocus":system,@"verified":@(good)};
        if(focused)CFRelease(focused);
        if(good)[confirmed addObject:last];else [confirmed removeAllObjects];
        if(confirmed.count==2)break;pump(.05);
    } while(NSProcessInfo.processInfo.systemUptime<end);
    emit(@{@"event":@"fixtureFocusAXEndpoint",@"observations":confirmed.count?confirmed:@[last?:@{}],
        @"verified":[NSNumber numberWithBool:confirmed.count==2]});
    return confirmed.count==2;
}
static BOOL activateExactFixture(NSDictionary *target) {
    // AppKit may decline a background app's own activation request. Use the
    // shipping exact-window focus sequence, only on this run's retained fixture.
    int32_t origin=frontmostApplication().processIdentifier;uint64_t originBirth=birth(origin);
    AXUIElementRef app=AXUIElementCreateApplication([target[@"pid"] intValue]),window=NULL;
    BOOL good=app&&originBirth&&AXUIElementSetMessagingTimeout(app,.15)==kAXErrorSuccess;
    if(good)window=copyFixtureAXWindow(app,target);
    good=good&&window&&AXUIElementSetMessagingTimeout(window,.15)==kAXErrorSuccess;
    emit(@{@"event":@"fixtureFocusAXBound",@"originalForegroundBirthAvailable":@(originBirth>0),
        @"exactWindowBound":@(window!=NULL),@"ready":@(good)});
    for(NSString *step in @[@"main",@"frontmost",@"raise"]) {
        if(!good)break;
        BOOL permitted=fixtureFocusWritePermitted(target,app,window,origin,originBirth);
        AXError result=kAXErrorFailure;
        if(permitted) {
            setupAXWrites++;
            if([step isEqual:@"main"])result=AXUIElementSetAttributeValue(window,kAXMainAttribute,kCFBooleanTrue);
            else if([step isEqual:@"frontmost"])result=AXUIElementSetAttributeValue(app,kAXFrontmostAttribute,kCFBooleanTrue);
            else result=AXUIElementPerformAction(window,kAXRaiseAction);
        }
        emit(@{@"event":@"fixtureFocusAXStep",@"step":step,@"writeAttempted":@(permitted),
            @"axError":permitted?@(result):NSNull.null,@"setupAXWrites":@(setupAXWrites),@"pid":target[@"pid"],@"window":target[@"number"]});
        good=permitted&&result==kAXErrorSuccess;
        if(good&&![step isEqual:@"raise"]) {
            double end=NSProcessInfo.processInfo.systemUptime+.9;BOOL observed=NO;
            do {
                if([step isEqual:@"main"]) {
                    CFTypeRef main=NULL;AXError read=AXUIElementCopyAttributeValue(app,kAXMainWindowAttribute,&main);
                    observed=read==kAXErrorSuccess&&main&&CFGetTypeID(main)==AXUIElementGetTypeID()&&CFEqual(main,window);
                    if(main)CFRelease(main);
                } else observed=frontmostApplication().processIdentifier==[target[@"pid"] intValue]&&ownerMatches(target);
                if(observed)break;pump(.025);
            } while(NSProcessInfo.processInfo.systemUptime<end);
            good=observed;
            emit(@{@"event":@"fixtureFocusAXStepReadback",@"step":step,@"confirmed":@(observed)});
            // Activation can already make this original window the true key
            // window. Verify that endpoint directly; a second AXWindows listing
            // and a redundant Raise are not prerequisites for a completed focus.
            if(good&&frontmostApplication().processIdentifier==[target[@"pid"] intValue]&&
               waitRetainedFixtureFocus(target,app,window))break;
        }
    }
    if(window)CFRelease(window);if(app)CFRelease(app);return good;
}
static BOOL prepareFixtureFocus(NSDictionary *target,NSString *phase) {
    fixtureFocusCommands++;
    BOOL acknowledged=ownerCommand(target,@"focus");
    BOOL ownerKey=waitOwnerState(target,@"key",YES);
    // Always collect the stronger system focus read, even if the fixture's
    // local key-window flag disagrees. A failure must identify which fact failed.
    BOOL exactFocus=waitFocusedFixture(target);
    BOOL usedAX=NO,activatedAX=NO;
    if(acknowledged&&(!ownerKey||!exactFocus)&&ownerMatches(target)) {
        usedAX=YES;activatedAX=activateExactFixture(target);
        ownerKey=waitOwnerState(target,@"key",YES);
        exactFocus=waitFocusedFixture(target);
    }
    int32_t front=frontmostApplication().processIdentifier;
    NSDictionary *state=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    emit(@{@"event":@"fixtureFocusPreparation",@"phase":phase,@"commandAcknowledged":@(acknowledged),
        @"ownerKey":@(ownerKey),@"exactForegroundFocus":@(exactFocus),@"frontPID":@(front),@"expectedPID":target[@"pid"],
        @"applicationActive":state[@"applicationActive"]?:NSNull.null,
        @"activationRequested":state[@"focusActivationRequested"]?:NSNull.null,
        @"exactAXAttempted":@(usedAX),@"exactAXSequenceConfirmed":@(activatedAX),@"setupAXWrites":@(setupAXWrites),
        @"commandSequence":state[@"commandSequence"]?:NSNull.null});
    return acknowledged&&(!usedAX||activatedAX)&&ownerKey&&exactFocus&&front==[target[@"pid"] intValue]&&ownerMatches(target);
}
static void check(NSString *name,BOOL passed,NSString *scope) {
    checks[name]=@{@"status":passed?@"PASS":@"FAIL",@"scope":scope};
    emit(@{@"event":@"check",@"name":name,@"status":passed?@"PASS":@"FAIL",@"scope":scope});
}
static BOOL yellowCycle(NSMutableDictionary *target,NSString *phase,NSMutableDictionary *guardRefusal) {
    // Capture the same original HID boundary as the product notice. The engine
    // independently rebinds a proposed sibling or held lease before using it.
    uint32_t input[5],current[5];
    np_stage_input_counts(input);
    NSDictionary *sibling=nil;
    for(NSDictionary *other in targets) {
        if(other==target || ![other[@"pid"] isEqual:target[@"pid"]] || ![other[@"birth"] isEqual:target[@"birth"]])continue;
        if(sibling || !ownerMatches(other))return NO;
        sibling=other;
    }
    BOOL held=[sibling[@"hidden"] boolValue];
    uint64_t space=held?[sibling[@"parking"] unsignedLongLongValue]:home.id;
    if(sibling && (!space || ![observe(sibling,space,!held)[@"verified"] boolValue]))return NO;
    NSRunningApplication *application=[NSRunningApplication runningApplicationWithProcessIdentifier:[target[@"pid"] intValue]];
    BOOL applicationVisible=application&&!application.hidden&&ownerMatches(target);
    NSUInteger ownedBefore=0;for(NSDictionary *other in targets)if([other[@"hidden"] boolValue])ownedBefore++;
    BOOL minimized=ownerCommand(target,@"minimize")&&waitOwnerState(target,@"miniaturized",YES);
    NPRequest peer={0};NPRequest *proof=NULL;
    if(minimized && sibling && [observe(sibling,space,!held)[@"verified"] boolValue] &&
       (held || [foregroundFocusSample(sibling)[@"verified"] boolValue])) {
        peer=windowRequest(sibling);peer.native_id=space;peer.operation=held?NP_HIDE_MINIMIZED:NP_READBACK;
        proof=&peer;
    }
    np_stage_input_counts(current);
    BOOL inputUnchanged=!memcmp(input,current,sizeof(input));NPReceipt observed={0};
    BOOL retired=minimized&&!memcmp(input,current,sizeof(input))&&hideOperationWithWitness(target,
        [phase stringByAppendingString:@"-retire"],NP_HIDE_MINIMIZED,proof,input,&observed)&&
        waitOwnerState(target,@"miniaturized",NO);
    BOOL restored=retired&&show(target,[phase stringByAppendingString:@"-return"])&&waitOwnerState(target,@"miniaturized",NO);
    BOOL refused=guardRefusal&&held&&proof&&minimized&&!retired&&inputUnchanged&&lastRequestFinished&&
        observed.status==NP_UNKNOWN&&observed.detail==218&&observed.native_id==0&&observed.owned==ownedBefore&&
        applicationVisible&&ownerMatches(target)&&!application.hidden&&waitOwnerState(target,@"miniaturized",YES)&&
        verify(target,home.id,NO,[phase stringByAppendingString:@"-refused-on-home"]);
    BOOL refusalReturned=NO;
    if(!retired) {
        BOOL returned=ownerCommand(target,@"restore");
        if(guardRefusal)refusalReturned=returned&&waitOwnerState(target,@"miniaturized",NO)&&
            verify(target,home.id,YES,[phase stringByAppendingString:@"-refusal-return"]);
    }
    BOOL bystanders=YES;
    for(NSDictionary *other in targets)if(other!=target) {
        BOOL visible=![other[@"hidden"] boolValue];uint64_t space=visible?home.id:[other[@"parking"] unsignedLongLongValue];
        bystanders=verify(other,space,visible,[phase stringByAppendingString:@"-bystander"])&&bystanders;
    }
    if(guardRefusal) {
        // This executable hosts the ABI in-process; only the real worker attaches
        // an owner-visibility journal. Its held-peer route must reject before an
        // application hide. This is a negative test, never a positive yellow pass.
        BOOL passed=refused&&refusalReturned&&bystanders;
        [guardRefusal addEntriesFromDictionary:@{@"status":passed?@"REFUSED_AND_RETURNED":@"FAIL",
            @"driver":@"inProcessCandidateABI",@"ownerVisibilityJournalAvailable":@NO,
            @"positiveYellowVerified":@NO,@"originalMinimized":@(minimized),@"inputUnchanged":@(inputUnchanged),
            @"refusedOnOriginalHome":@(refused),@"targetReturnedWithTwoPhysicalReads":@(refusalReturned),
            @"bystandersPreserved":@(bystanders),@"applicationStayedVisible":[NSNumber numberWithBool:(applicationVisible&&!application.hidden)],
            @"target":@{@"pid":target[@"pid"],@"birth":target[@"birth"],@"number":target[@"number"]},
            @"heldPeer":@{@"number":sibling[@"number"]?:@0,@"parking":@(space)},@"home":@(home.id),
            @"ownedBefore":@(ownedBefore),@"request":@{@"operation":@(NP_HIDE_MINIMIZED),@"status":@(observed.status),
                @"detail":@(observed.detail),@"nativeSpace":@(observed.native_id),@"owned":@(observed.owned)}}];
        return passed;
    }
    return minimized&&retired&&restored&&bystanders;
}
static BOOL selectOnly(NSArray<NSNumber *> *indices,NSString *phase) {
    // Restore the incoming real windows, then retire the outgoing real windows. No corner path exists.
    for(NSNumber *i in indices){NSMutableDictionary *t=targets[i.unsignedIntegerValue];
        if([t[@"hidden"] boolValue]&&!show(t,[phase stringByAppendingString:@"/show"]))return NO;}
    for(NSUInteger i=0;i<targets.count;i++)if(![indices containsObject:@(i)]&&!hide(targets[i],[phase stringByAppendingString:@"/hide"]))return NO;
    for(NSUInteger i=0;i<targets.count;i++){BOOL visible=[indices containsObject:@(i)];
        uint64_t space=visible?home.id:[targets[i][@"parking"] unsignedLongLongValue];
        if(!verify(targets[i],space,visible,[phase stringByAppendingString:@"/all-members"]))return NO;}
    return YES;
}
static NSDictionary *spaceIdentity(id value) {
    if(![value isKindOfClass:NSDictionary.class])return @{@"class":value?NSStringFromClass([value class]):@"nil"};
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSString *key in @[@"id64",@"ManagedSpaceID",@"type",@"uuid"]) {
        id field=value[key];
        if(field)result[key]=@{@"class":NSStringFromClass([field class]),
            @"value":([field isKindOfClass:NSString.class]||[field isKindOfClass:NSNumber.class])?field:NSNull.null};
    }
    return result;
}
static NSDictionary *contextSnapshot(void) {
    int c=np_stage_connection();NPStageDesktop desktop[512];int count=np_stage_desktops(c,desktop,512),current=0;
    NSMutableArray *rows=[NSMutableArray array];
    for(int i=0;i<count;i++){current+=desktop[i].current&&!desktop[i].kind;
        [rows addObject:@{@"id":@(desktop[i].id),@"type":@(desktop[i].kind),@"current":@(desktop[i].current)}];}
    uint64_t ids[2048];int allCount=np_stage_all_spaces(c,ids,2048);
    NSMutableArray *allIDs=[NSMutableArray array];for(int i=0;i<allCount;i++)[allIDs addObject:@(ids[i])];
    int checked=np_stage_checked_inventory(c,ids,2048);
    NSMutableArray *rawDisplays=[NSMutableArray array];
    void *sky=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LOCAL|RTLD_NOW);
    CFArrayRef (*managed)(int)=sky?dlsym(sky,"SLSCopyManagedDisplaySpaces"):NULL;
    uint64_t (*directHome)(int,CFStringRef)=sky?dlsym(sky,"SLSManagedDisplayGetCurrentSpace"):NULL;
    CFTypeRef raw=managed?managed(c):NULL;
    if(raw&&CFGetTypeID(raw)==CFArrayGetTypeID())for(id value in (__bridge NSArray *)raw) {
        if(![value isKindOfClass:NSDictionary.class]){[rawDisplays addObject:@{@"class":NSStringFromClass([value class])}];continue;}
        id token=value[@"Display Identifier"];NSMutableArray *roster=[NSMutableArray array];
        id spaces=value[@"Spaces"];if([spaces isKindOfClass:NSArray.class])for(id item in spaces)[roster addObject:spaceIdentity(item)];
        [rawDisplays addObject:@{@"displayIdentifier":[token isKindOfClass:NSString.class]?token:NSNull.null,
            @"current":spaceIdentity(value[@"Current Space"]),@"spaces":roster,
            @"directCurrentID":@([token isKindOfClass:NSString.class]&&directHome?directHome(c,(__bridge CFStringRef)token):0)}];
    }
    BOOL rawReadable=raw&&CFGetTypeID(raw)==CFArrayGetTypeID();if(raw)CFRelease(raw);
    CFDictionaryRef (*sessionReader)(void)=dlsym(RTLD_DEFAULT,"CGSessionCopyCurrentDictionary");
    CFDictionaryRef session=sessionReader?sessionReader():NULL;NSMutableDictionary *sessionFields=[NSMutableDictionary dictionary];
    NSDictionary *sessionKeys=@{@"userID":(__bridge NSString *)kCGSessionUserIDKey,
        @"onConsole":(__bridge NSString *)kCGSessionOnConsoleKey,@"loginDone":(__bridge NSString *)kCGSessionLoginDoneKey,
        @"screenLocked":@"CGSSessionScreenIsLocked"};
    if(session&&CFGetTypeID(session)==CFDictionaryGetTypeID())for(NSString *label in sessionKeys) {
        id value=((__bridge NSDictionary *)session)[sessionKeys[label]];
        if([value isKindOfClass:NSNumber.class])sessionFields[label]=value;
    }
    if(session)CFRelease(session);
    CGRect screen=CGDisplayBounds(CGMainDisplayID());__block NSMutableArray *appKitScreens=[NSMutableArray array];
    __block NSMutableArray *systemProcesses=[NSMutableArray array];__block BOOL applicationRunning=NO;
    void (^readScreens)(void)=^{for(NSScreen *item in NSScreen.screens){NSRect f=item.frame;
        [appKitScreens addObject:@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]];}
        applicationRunning=NSApp.running;
        for(NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications)
            if([@[@"com.apple.dock",@"com.apple.WindowManager",@"com.apple.MissionControl"] containsObject:app.bundleIdentifier?:@""])
                [systemProcesses addObject:@{@"bundleIdentifier":app.bundleIdentifier,@"pid":@(app.processIdentifier)}];};
    if(NSThread.isMainThread)readScreens();else dispatch_sync(dispatch_get_main_queue(),readScreens);
    uint32_t active=0,online=0;(void)CGGetActiveDisplayList(0,NULL,&active);(void)CGGetOnlineDisplayList(0,NULL,&online);
    CFUUIDRef mainUUID=CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID());NSString *uuid=nil;
    if(mainUUID){uuid=CFBridgingRelease(CFUUIDCreateString(NULL,mainUUID));CFRelease(mainUUID);}
    return @{@"connection":@(c),@"desktopReadCount":@(count),@"ordinaryCurrentCount":@(current),@"desktops":rows,
        @"allSpaceCount":@(allCount),@"allSpaceIDs":allIDs,@"checkedInventoryCount":@(checked),@"rawManagedReadable":@(rawReadable),
        @"rawManagedDisplays":rawDisplays,@"session":sessionFields,@"uid":@(getuid()),@"appKitScreens":appKitScreens,
        @"applicationRunning":@(applicationRunning),@"systemProcesses":systemProcesses,
        @"symbols":@(np_stage_symbols()),@"mainDisplayUUID":uuid?:NSNull.null,
        @"mainDisplayMirrored":[NSNumber numberWithBool:CGDisplayIsInMirrorSet(CGMainDisplayID())],
        @"activeDisplayCount":@(active),@"onlineDisplayCount":@(online),@"mainDisplay":@(CGMainDisplayID()),
        @"mainDisplayBounds":@[@(screen.origin.x),@(screen.origin.y),@(screen.size.width),@(screen.size.height)]};
}
static int inspectContext(NSString *path) {
    @autoreleasepool {
        NSMutableDictionary *report=[contextSnapshot() mutableCopy];report[@"schema"]=@1;
        report[@"windowWrites"]=@0;report[@"qualificationGranted"]=@NO;
        NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
        return data&&[data writeToFile:path options:NSDataWritingAtomic error:NULL]?0:1;
    }
}
#include "yellow-focus-probe.inc"
#include "rapid-native-fullscreen.inc"
#include "native-split-control.inc"
#include "native-split-series.inc"

static int runScenario(NSString *configuration) {
    @autoreleasepool {
        NSDictionary *config=readJSON(configuration);outDirectory=config[@"output"];runNonce=config[@"nonce"];
        if(![outDirectory isKindOfClass:NSString.class]||![[NSUUID alloc]initWithUUIDString:runNonce])return 2;
        timeline=[NSMutableArray array];checks=[NSMutableDictionary dictionary];targets=[NSMutableArray array];generation=NSUUID.UUID;
        for(NSString *name in @[@"launchCanary",@"initialVisibleBindings",@"initialYellowButton",@"foreignRoundTrip",@"sameAppIndependent",@"crossAppGroup",@"repeatedSwitch",@"yellowButton",@"focusRestore",@"cleanup"])
            checks[name]=@{@"status":@"NOT_RUN"};
        NSRunningApplication *original=frontmostApplication();
        uint64_t originalBirth=original?birth(original.processIdentifier):0;
        char build[64]={0};size_t length=sizeof(build);(void)sysctlbyname("kern.osversion",build,&length,NULL,0);
        int sip=np_stage_sip_enabled();
        emit(@{@"event":@"environment",@"kernelBuild":@(build),@"sipEnabled":sip<0?NSNull.null:[NSNumber numberWithBool:sip==1],
            @"exactTarget":[NSNumber numberWithBool:np_stage_target_build()==1],@"accessibility":[NSNumber numberWithBool:AXIsProcessTrusted()],@"controllerPID":@(getpid())});
        emit(@{@"event":@"readOnlyConsoleContext",@"context":contextSnapshot()});
        NSString *status=@"BLOCKED",*reason=@"ordinaryDesktopUnavailable";BOOL clean=YES,all=NO;
        NSArray *originalSpaces=nil,*originalManagedTopology=nil;NPReceipt receipt={0};
        BOOL yellowFocus=[config[@"engineScenario"] isEqual:@"yellow-focus"];
        BOOL canaryFocus=[config[@"engineScenario"] isEqual:@"canaryFrontmost"];
        BOOL lifecycleBaseline=[config[@"engineScenario"] isEqual:@"productLifecycleBaseline"];
        BOOL baselineOnly=lifecycleBaseline||[config[@"engineScenario"] isEqual:@"mixedSelectionBaseline"];
        BOOL nativeControl=baselineOnly&&[config[@"nativeFullscreenControl"] isEqual:@YES];
        BOOL splitControl=baselineOnly&&[config[@"nativeSplitControl"] isEqual:@YES];
        // Every read-only product baseline uses the original fixtures' scope.
        // Standalone native mechanism probes keep their separate restrictions.
        BOOL fixtureScopedBaseline=baselineOnly&&!nativeControl&&!splitControl;
        NSDictionary *focusDiagnostic=nil,*nativeFullscreen=nil,*nativeSplit=nil;
        NSMutableDictionary *yellowGuardRefusal=nil;
        connection=np_stage_connection();NPStageDesktop desktops[512];int n=np_stage_desktops(connection,desktops,512),homes=0;
        for(int i=0;i<n;i++)if(desktops[i].current&&!desktops[i].kind){home=desktops[i];homes++;}
        originalSpaces=allSpaces();
        originalManagedTopology=managedDesktopTopology();
        NSMutableArray *desktopRows=[NSMutableArray array];
        for(int i=0;i<n;i++)[desktopRows addObject:@{@"id":@(desktops[i].id),@"kind":@(desktops[i].kind),@"current":@(desktops[i].current)}];
        emit(@{@"event":@"ordinaryDesktopPreflight",@"connection":@(connection),@"desktopReadCount":@(n),
            @"currentOrdinaryCount":@(homes),@"desktops":desktopRows,@"spaceInventoryReadable":[NSNumber numberWithBool:originalSpaces!=nil],
            @"spaceInventory":originalSpaces?:@[]});
        if(homes!=1&&!fixtureScopedBaseline){reason=@"ordinaryCurrentDesktopCountNotOne";goto finish;}
        if(!originalSpaces){reason=@"windowServerSpaceInventoryUnreadable";goto finish;}
        if(baselineOnly&&!originalManagedTopology){reason=@"managedDesktopTopologyUnreadable";goto finish;}
        {
            CFPropertyListRef raw=CFPreferencesCopyAppValue(CFSTR("GloballyEnabled"),CFSTR("com.apple.WindowManager"));
            BOOL enabled=raw&&[(__bridge id)raw respondsToSelector:@selector(boolValue)]&&[(__bridge id)raw boolValue];if(raw)CFRelease(raw);
            if(enabled){reason=@"appleStageManagerEnabled";goto finish;}
        }
        for(NSDictionary *owner in config[@"fixtures"]) {
            NSDictionary *state=readJSON([owner[@"directory"] stringByAppendingPathComponent:@"state.json"]);
            if(![state[@"nonce"] isEqual:runNonce]){reason=@"fixtureNonceMismatch";goto finish;}
            for(NSDictionary *window in state[@"windows"]) {
                NSMutableDictionary *t=[@{@"pid":state[@"pid"],@"birth":state[@"birth"],@"number":window[@"number"],
                    @"index":window[@"index"],@"directory":owner[@"directory"],@"executable":owner[@"executable"],
                    @"group":NSUUID.UUID.UUIDString,@"member":NSUUID.UUID.UUIDString,@"lifetime":NSUUID.UUID.UUIDString,
                    @"hidden":@NO,@"attempted":@NO} mutableCopy];
                NPStageWindow observed={0};
                if(!ownerMatches(t)||np_stage_window([t[@"number"] unsignedIntValue],&observed)!=1){reason=@"fixtureIdentityMismatch";goto finish;}
                t[@"frame"]=@[@(observed.rect[0]),@(observed.rect[1]),@(observed.rect[2]),@(observed.rect[3])];[targets addObject:t];
            }
        }
        if(targets.count!=3 || ![targets[0][@"pid"] isEqual:targets[1][@"pid"]] || [targets[1][@"pid"] isEqual:targets[2][@"pid"]]) {
            reason=@"threeWindowsInTwoForeignProcessesRequired";goto finish;
        }
        if(fixtureScopedBaseline) {
            // Several displays can each have an ordinary current desktop. The
            // read-only baseline belongs to these three original fixtures, not
            // whichever display happens to be last in the global inventory.
            uint64_t sharedHome=0;
            for(NSDictionary *target in targets) {
                uint64_t spaces[128];int count=np_stage_membership(connection,[target[@"number"] unsignedIntValue],spaces,128);
                if(count!=1||!spaces[0]||(sharedHome&&sharedHome!=spaces[0])){reason=@"fixtureSharedHomeUnconfirmed";goto finish;}
                sharedHome=spaces[0];
            }
            int matches=0;
            for(int i=0;i<n;i++)if(desktops[i].id==sharedHome&&desktops[i].current&&!desktops[i].kind){home=desktops[i];matches++;}
            if(matches!=1){reason=@"fixtureCurrentOrdinaryHomeUnconfirmed";goto finish;}
            emit(@{@"event":@"fixtureOrdinaryDesktopSelected",@"home":@(home.id),
                @"display":[[NSUUID alloc]initWithUUIDBytes:home.display].UUIDString,@"globalCurrentOrdinaryCount":@(homes)});
        }
        for(NSDictionary *target in targets) {
            if(!verify(target,home.id,YES,@"baseline")){reason=@"fixtureNotOnOriginalDesktop";goto finish;}
        }
        if(yellowFocus&&([config[@"yellowHandoffExperiment"] isEqual:@"homeThenHide"]||
                         [config[@"yellowHandoffExperiment"] isEqual:@"parkedOwner"]||
                         [config[@"yellowHandoffExperiment"] isEqual:@"freshParkedOwner"]||
                         [config[@"yellowHandoffExperiment"] isEqual:@"freshVisibleResponder"])){
            // Enroll both members before the first native binding. The parked
            // sibling keeps the original group slot alive for the single HIDE.
            targets[1][@"group"]=targets[0][@"group"];
        }
        if(splitControl) {
            if(config[@"nativeSplitSeriesPairs"]) {
                nativeSplit=observeNativeSplitSeries(targets,originalSpaces,config[@"nativeSplitSeriesPairs"]);
            } else {
                nativeSplit=observeNativeSplit(targets,originalSpaces,outDirectory);
            }
            all=[nativeSplit[@"observed"] boolValue];
            reason=all?@"nativePairAndOriginalReturnObserved":@"nativePairOrOriginalReturnUnconfirmed";goto finish;
        }
        if(nativeControl) {
            nativeFullscreen=rapidNativeFullscreen(targets[2],originalSpaces);all=[nativeFullscreen[@"observed"] boolValue];
            reason=all?@"nativeFullscreenAndOriginalWindowsObserved":@"nativeFullscreenOrOriginalReturnUnavailable";goto finish;
        }
        if(baselineOnly) {
            all=YES;reason=@"originalInventoryAndForeignWindowsObserved";goto finish;
        }
        // Establish a real, controlled foreground before the canary captures focus.
        // An idle desktop can legitimately have no AXFocusedApplication at all.
        if(!prepareFixtureFocus(targets[0],@"beforeLaunchCanary")) {
            reason=@"controlledFixtureFocusUnavailable";goto finish;
        }
        emit(@{@"event":@"controlledFixtureFocusPrepared",@"pid":targets[0][@"pid"],@"window":targets[0][@"number"]});
        if(np_engine_create_spaces_candidate(&engine)!=NP_OK || np_engine_epoch(engine,&epoch)!=NP_OK){reason=@"candidateHandleUnavailable";goto finish;}
        {
            NPRequest r={.size=sizeof(r),.version=NP_ENGINE_ABI,.backend=NP_SPACES,.timeout_ms=5000,.epoch=epoch};
            NSDictionary *target=targets[0];
            id app=canaryFocus?CFBridgingRelease(AXUIElementCreateApplication([target[@"pid"] intValue])):nil;
            id originalWindow=app?CFBridgingRelease(copyFixtureAXWindow((__bridge AXUIElementRef)app,target)):nil;
            if(canaryFocus && (!originalWindow || !waitRetainedFixtureFocus(target,(__bridge AXUIElementRef)app,(__bridge AXUIElementRef)originalWindow))) {
                reason=@"originalFocusBeforeCanaryUnconfirmed";goto finish;
            }
            BOOL launched=request(&r,NP_LAUNCH,@"launch-canary",&receipt);
            checks[@"launchCanary"]=@{@"status":launched?@"PASS":@"BLOCKED",@"scope":@"controller-owned panel only"};
            if(!launched){reason=@"candidateCanaryNotConfirmed";goto finish;}
            if(canaryFocus) {
                all=waitRetainedFixtureFocus(target,(__bridge AXUIElementRef)app,(__bridge AXUIElementRef)originalWindow);
                reason=all?@"originalRetainedReceiverAfterCanary":@"originalFocusAfterCanaryUnconfirmed";goto finish;
            }
        }
        status=@"FAIL";
        {
            BOOL bound=YES;const uint32_t required=NP_VISIBLE|NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID;
            for(NSDictionary *target in targets) {
                for(NSUInteger sample=0;sample<2&&bound;sample++) {
                    NPRequest r=windowRequest(target);NPReceipt observed={0};
                    NSString *phase=[NSString stringWithFormat:@"initial-visible/%@/%lu",target[@"number"],(unsigned long)sample];
                    bound=request(&r,NP_READBACK,phase,&observed)&&(observed.flags&required)==required&&
                        (observed.flags&(NP_HIDDEN|NP_OWNED))==0&&observed.owned==0&&observed.native_id==home.id;
                    double frame[]={observed.frame.x,observed.frame.y,observed.frame.width,observed.frame.height};
                    for(NSUInteger coordinate=0;coordinate<4;coordinate++)
                        bound=bound&&isfinite(frame[coordinate])&&fabs(frame[coordinate]-[target[@"frame"][coordinate] doubleValue])<=1;
                    emit(@{@"event":@"initialVisibleBinding",@"phase":phase,@"window":target[@"number"],
                        @"frame":@[@(frame[0]),@(frame[1]),@(frame[2]),@(frame[3])],@"home":@(observed.native_id),@"verified":@(bound)});
                    if(bound)pump(.035);
                }
                if(bound)bound=verify(target,home.id,YES,@"initial-visible-independent");
                if(!bound)break;
            }
            check(@"initialVisibleBindings",bound,@"two existing NP_READBACK receipts per initial visible foreign window; retained standard AX identity, original home and frame; no Space write");
            if(!bound){reason=@"initialVisibleBindingsFailed";goto finish;}
        }
        if(yellowFocus) {
            focusDiagnostic=runYellowFocus(config);
            if([config[@"hostedKeyboardProbe"] isEqual:@YES]&&[NSProcessInfo.processInfo.environment[@"GITHUB_ACTIONS"] isEqual:@"true"]&&
               [NSProcessInfo.processInfo.environment[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]&&
               [NSProcessInfo.processInfo.environment[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"]&&
               [config[@"yellowHandoffExperiment"] isEqual:@"ownerSurfaceCensus"]&&
               [NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_DOCUMENT_CONTROL"] isEqual:@"1"]){
                NSMutableDictionary *combined=[focusDiagnostic mutableCopy];
                BOOL ready=fixtureConsoleAvailable()&&selectOnly(@[@0,@1,@2],@"document-control/return-three-originals")&&
                    prepareFixtureFocus(targets[0],@"document-control/return-controlled-owner");
                combined[@"documentSurfaceControl"]=ready?originalDocumentSurfaceControl(config[@"documentControlDesktops"],
                    (YellowNumberReader)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow")):@{@"observed":@NO,@"reason":@"originalVisibleBindingsUnavailable"};
                focusDiagnostic=combined;
            }
            all=[focusDiagnostic[@"observed"] boolValue];
            reason=focusDiagnostic[@"outcome"];
            status=all?@"YELLOW_FOCUS_OBSERVED":@"UNKNOWN";
            goto finish;
        }
        {
            BOOL good=yellowCycle(targets[0],@"initial-yellow-button",nil);
            check(@"initialYellowButton",good,@"first yellow minimize before any ordinary HIDE/SHOW, using the initially retained standard AX window; independent bystanders and return");
            if(!good){reason=@"initialYellowButtonFailed";goto finish;}
        }
        reason=@"foreignRoundTripFailed";status=@"FAIL";
        {
            BOOL good=hide(targets[0],@"foreign-hide")&&verify(targets[1],home.id,YES,@"same-app-bystander")&&
                verify(targets[2],home.id,YES,@"other-app-bystander")&&show(targets[0],@"foreign-return");
            check(@"foreignRoundTrip",good,@"foreign window, same-app sibling and other-app bystander");
            if(!good)goto finish;
            check(@"sameAppIndependent",YES,@"only one of two windows from the same foreign app left the ordinary desktop");
        }
        reason=@"crossAppGroupFailed";
        if(!selectOnly(@[@0,@2],@"cross-app-combination")){check(@"crossAppGroup",NO,@"two foreign apps visible, same-app sibling hidden");goto finish;}
        check(@"crossAppGroup",YES,@"two foreign apps visible, same-app sibling hidden; engine calls, not R4 input");
        {
            NSUInteger cycles=MAX(1,MIN(50,[config[@"iterations"] unsignedIntegerValue]));BOOL good=YES;
            for(NSUInteger i=0;i<cycles&&good;i++)good=selectOnly(@[@1],[NSString stringWithFormat:@"cycle-%lu/B",(unsigned long)i])&&
                selectOnly(@[@2],[NSString stringWithFormat:@"cycle-%lu/C",(unsigned long)i])&&
                selectOnly(@[@0],[NSString stringWithFormat:@"cycle-%lu/A",(unsigned long)i]);
            check(@"repeatedSwitch",good,@"A→B→C→A through candidate ABI with independent readback");
            if(!good){reason=@"repeatedSwitchFailed";goto finish;}
        }
        {
            yellowGuardRefusal=[NSMutableDictionary dictionary];
            BOOL good=yellowCycle(targets[0],@"yellow-button",yellowGuardRefusal);
            checks[@"yellowButton"]=@{@"status":@"BLOCKED",@"reason":@"requiresOriginalWorkerOwnerVisibilityJournal"};
            emit(@{@"event":@"check",@"name":@"yellowButton",@"status":@"BLOCKED",
                @"scope":@"positive held-peer yellow is exercised by the original worker/Host lifecycle, not this in-process ABI driver"});
            check(@"yellowButtonGuardedRefusal",good,@"in-process ABI without a worker journal: exact refusal before owner hide, original home return and unchanged companions");
            if(!good){reason=@"yellowButtonGuardedRefusalUnconfirmed";goto finish;}
        }
        {
            BOOL focused=prepareFixtureFocus(targets[0],@"afterWindowRestoration");
            check(@"focusRestore",focused,@"fixture-owned focus witness after exact window restoration");
            if(!focused){reason=@"focusReturnFailed";goto finish;}
        }
        all=YES;reason=@"verified";
    finish: ;
        // Keep the behavior outcome independent of final cleanup. A restore
        // can return a window home even if later receipt validation rejects it;
        // release and physical readback can still prove complete cleanup.
        NSString *operationStatus=all?@"PASS":status,*operationReason=reason;
        BOOL releaseVerified=YES,destroyVerified=YES,hadEngine=engine!=0;
        if(engine){
            double releaseDeadline=NSProcessInfo.processInfo.systemUptime+4;NSUInteger attempt=0;
            do {
                uint32_t remaining=(uint32_t)MAX(1,(releaseDeadline-NSProcessInfo.processInfo.systemUptime)*1000);
                NPRequest release={.size=sizeof(release),.version=NP_ENGINE_ABI,.backend=NP_SPACES,.timeout_ms=remaining,.epoch=epoch};
                NSString *phase=[NSString stringWithFormat:@"cleanup-all-spaces/%lu",(unsigned long)++attempt];
                releaseVerified=requestBefore(&release,NP_RELEASE_SPACES,phase,&receipt,releaseDeadline)&&receipt.owned==0;
                // A consumed failure can be retried through the same retained
                // leases. Never enqueue another writer behind an unconsumed call.
                if(releaseVerified||!lastRequestFinished)break;
                pump(.05);
            } while(NSProcessInfo.processInfo.systemUptime<releaseDeadline);
            uint32_t destroyed=np_engine_destroy(engine);destroyVerified=destroyed==NP_OK;
            emit(@{@"event":@"engineDestroyed",@"status":@(destroyed)});
        }
        NSMutableArray *finalObservations=[NSMutableArray array];NSDictionary *lastRestorationSample=nil;
        if(originalSpaces) {
            double deadline=NSProcessInfo.processInfo.systemUptime+2.5;
            do {
                NSArray *managedBefore=baselineOnly?managedDesktopTopology():nil;
                NSArray *before=allSpaces();NSMutableArray *windows=[NSMutableArray array];BOOL windowsHome=YES;
                for(NSDictionary *target in targets){NSDictionary *row=observe(target,home.id,YES);[windows addObject:row];windowsHome=[row[@"verified"] boolValue]&&windowsHome;}
                NSArray *after=allSpaces();BOOL inventoryRestored=[before isEqual:originalSpaces]&&[after isEqual:originalSpaces];
                NSArray *managedAfter=baselineOnly?managedDesktopTopology():nil;
                BOOL managedRestored=!baselineOnly||([managedBefore isEqual:originalManagedTopology]&&[managedAfter isEqual:originalManagedTopology]);
                BOOL verified=inventoryRestored&&windowsHome&&managedRestored;
                NSMutableDictionary *sample=[@{@"inventoryBefore":before?:NSNull.null,@"inventoryAfter":after?:NSNull.null,
                    @"originalInventoryRestored":@(inventoryRestored),@"windows":windows,@"verified":@(verified)} mutableCopy];
                if(baselineOnly)[sample addEntriesFromDictionary:@{@"managedBefore":managedBefore?:NSNull.null,
                    @"managedAfter":managedAfter?:NSNull.null,@"originalManagedTopologyRestored":@(managedRestored)}];
                lastRestorationSample=sample;
                if(verified)[finalObservations addObject:sample];else [finalObservations removeAllObjects];
                if(finalObservations.count==2)break;
                pump(.035);
            } while(NSProcessInfo.processInfo.systemUptime<deadline);
            clean=finalObservations.count==2&&releaseVerified&&destroyVerified;
        } else {
            // The UUID/topology preflight can stop before an engine or any
            // target lease exists. No Space operation occurred in this case.
            clean=!hadEngine&&targets.count==0&&writeCount==0;
        }
        emit(@{@"event":@"cleanupFinalReadback",@"observations":finalObservations,
            @"lastObservation":lastRestorationSample?:NSNull.null,
            @"engineReleaseConfirmed":@(releaseVerified),@"engineDestroyConfirmed":@(destroyVerified),@"verified":@(clean)});
        check(@"cleanup",clean,@"all enrolled foreign windows on their original desktop; no owned Space remains");
        int32_t front=frontmostApplication().processIdentifier;
        BOOL testFront=front==getpid();for(NSDictionary *t in targets)testFront=testFront||front==[t[@"pid"] intValue];
        if(!baselineOnly&&![config[@"yellowHandoffExperiment"] isEqual:@"appFrontmost"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"homeThenHide"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"originalRaise"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"originalDockRestore"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"applicationHideVisible"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"applicationHide"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"parkedOwner"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"freshParkedOwner"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"freshVisibleResponder"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"ownerVisibility"]&&
           ![config[@"yellowHandoffExperiment"] isEqual:@"visibleReceiver"]&&testFront&&original&&birth(original.processIdentifier)==originalBirth)
            dispatch_sync(dispatch_get_main_queue(), ^{ [original activateWithOptions:0]; });
        if(!clean){status=@"UNKNOWN";reason=@"cleanupUnconfirmed";}else if(all)status=baselineOnly?@"FOREIGN_BASELINE_OBSERVED":(yellowFocus?@"YELLOW_FOCUS_OBSERVED":@"FOREIGN_ENGINE_PASS");
        NSMutableDictionary *report=[@{@"schema":@1,@"status":status,@"reason":reason,@"nonce":runNonce,@"checks":checks,
            @"cleanup":@(clean),@"operationStatus":operationStatus,@"operationReason":operationReason,
            @"windowWrites":@(writeCount),@"windowWritesScope":@"engine hide/restore request attempts, including rejected or unverified requests",
            @"setupAXWrites":@(setupAXWrites),@"fixtureFocusCommands":@(fixtureFocusCommands),
            @"foreignProcesses":[NSNumber numberWithBool:targets.count==3],
            @"enrolledWindows":targets,@"originalSpaceInventory":originalSpaces?:@[],@"ordinaryHome":@(home.id),
            @"originalManagedDesktopTopology":originalManagedTopology?:NSNull.null,
            @"targetEnvironment":@{ @"kernelBuild":@(build),@"sipEnabled":sip<0?NSNull.null:[NSNumber numberWithBool:sip==1],
                @"exactTarget":[NSNumber numberWithBool:np_stage_target_build()==1]},
            @"R4ProductPath":@"NOT_RUN",@"missionControl":@"NOT_RUN",@"desktopGestures":@"NOT_RUN",@"fullScreenSplitView":@"NOT_RUN",
            @"qualificationGranted":@NO} mutableCopy];
        if(lifecycleBaseline){
            report[@"engineScenario"]=@"productLifecycleBaseline";
            report[@"engineCreated"]=@(hadEngine);
            report[@"baselineFinalObservations"]=finalObservations;
        }
        if(canaryFocus) {
            report[@"engineScenario"]=@"canaryFrontmost";report[@"engineCreated"]=@(hadEngine);
            report[@"finalObservations"]=finalObservations;
            if(clean && all)report[@"status"]=status=@"CANARY_FRONTMOST_OBSERVED";
        }
        if(focusDiagnostic)report[@"yellowFocus"]=focusDiagnostic;
        if(yellowGuardRefusal)report[@"legacyOwnerVisibilityRefusal"]=yellowGuardRefusal;
        if(splitControl){
            report[@"nativeSplitControl"]=nativeSplit?:NSNull.null;report[@"engineCreated"]=@(hadEngine);
            report[@"finalObservations"]=finalObservations;
            if(clean&&all)report[@"status"]=status=@"NATIVE_SPLIT_CONTROL_OBSERVED";
        }
        if(nativeControl){
            report[@"nativeFullscreenControl"]=nativeFullscreen?:NSNull.null;report[@"engineCreated"]=@(hadEngine);
            if(clean&&all)report[@"status"]=status=@"NATIVE_FULLSCREEN_CONTROL_OBSERVED";
        }
        NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
        [data writeToFile:[outDirectory stringByAppendingPathComponent:@"engine-result.json"] options:NSDataWritingAtomic error:NULL];
        emit(@{@"event":@"terminal",@"status":status,@"reason":reason,@"cleanup":@(clean)});
        return ([status isEqual:@"NATIVE_SPLIT_CONTROL_OBSERVED"]||[status isEqual:@"CANARY_FRONTMOST_OBSERVED"]||[status isEqual:@"NATIVE_FULLSCREEN_CONTROL_OBSERVED"]||[status isEqual:@"FOREIGN_ENGINE_PASS"]||[status isEqual:@"YELLOW_FOCUS_OBSERVED"]||[status isEqual:@"FOREIGN_BASELINE_OBSERVED"])?0:([status isEqual:@"BLOCKED"]?2:1);
    }
}

// This mode never creates an engine or submits a window operation. A separate
// process verifies the product's held checkpoint and its worker's crash recovery.
// Accept a departed fixture only after its direct parent reaps it. Independently
// confirm the original process generation and the exact global window number.
static NSDictionary *observeExitedFixture(NSDictionary *target) {
    int pid=[target[@"pid"] intValue]; struct proc_bsdinfo info={0}; errno=0;
    int bytes=proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info)), readError=errno;
    BOOL stamped=bytes==sizeof(info)&&info.pbi_pid==(unsigned)pid&&info.pbi_uid==getuid()&&
        info.pbi_start_tvsec>0&&info.pbi_start_tvusec<1000000;
    uint64_t observed=stamped?info.pbi_start_tvsec*1000000+info.pbi_start_tvusec:0;
    BOOL exited=(bytes<=0&&readError==ESRCH)||(stamped&&observed!=[target[@"birth"] unsignedLongLongValue]);
    CFArrayRef numbers=CGWindowListCreate(kCGWindowListOptionAll,kCGNullWindowID);
    CFIndex count=numbers?CFArrayGetCount(numbers):0; BOOL absent=count>0;
    for(CFIndex i=0;i<count;i++) {
        uintptr_t number=(uintptr_t)CFArrayGetValueAtIndex(numbers,i);
        if(!number||number>UINT32_MAX||number==[target[@"number"] unsignedIntValue]) { absent=NO; break; }
    }
    if(numbers)CFRelease(numbers);
    return @{@"number":target[@"number"],@"pid":target[@"pid"],@"birth":target[@"birth"],
        @"procReadBytes":@(bytes),@"procReadErrno":@(readError),@"observedBirth":@(observed),
        @"ownerGenerationExited":@(exited),@"completeCGWindowAbsence":@(absent),@"verified":@(exited&&absent)};
}

static int readExitedControls(NSString *configPath, NSString *output) {
    NSDictionary *config=readJSON(configPath);NSArray *numbers=config[@"numbers"],*original=config[@"originalSpaces"];
    if(![[NSUUID alloc] initWithUUIDString:config[@"nonce"]]||numbers.count!=2||[NSSet setWithArray:numbers].count!=2||
       !original.count||[config[@"pid"] intValue]<=1||![config[@"birth"] unsignedLongLongValue])return 2;
    NSMutableArray *pair=[NSMutableArray array];BOOL confirmed=YES;connection=np_stage_connection();
    for(NSUInteger i=0;i<2;i++){
        pump(.12);NSArray *before=allSpaces();NSMutableArray *rows=[NSMutableArray array],*failures=[NSMutableArray array],*found=[NSMutableArray array];
        for(NSNumber *number in numbers){
            if(![number isKindOfClass:NSNumber.class]||number.longLongValue<=0||number.unsignedLongLongValue>UINT32_MAX)return 2;
            NSDictionary *row=observeExitedFixture(@{@"number":number,@"pid":config[@"pid"],@"birth":config[@"birth"]});
            confirmed=confirmed&&[row[@"verified"] isEqual:@YES];[rows addObject:row];
        }
        for(NSNumber *space in before){
            uint64_t members[8192];int count=np_stage_occupants(connection,space.unsignedLongLongValue,members,8192);
            if(count<0){[failures addObject:space];continue;}
            for(int j=0;j<count;j++)if([numbers containsObject:@(members[j])])[found addObject:@{@"window":@(members[j]),@"space":space}];
        }
        NSArray *after=allSpaces();
        confirmed=confirmed&&[before isEqual:original]&&[after isEqual:original]&&!found.count&&!failures.count;
        [pair addObject:@{@"ownerAndCG":rows,@"opening":before?:NSNull.null,@"closing":after?:NSNull.null,
            @"failedReverse":failures,@"remainingMembership":found}];
    }
    NSDictionary *receipt=@{@"nonce":config[@"nonce"],@"confirmed":@(confirmed),@"samples":pair};
    NSData *data=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingSortedKeys error:NULL];
    return [data writeToFile:output options:NSDataWritingAtomic error:NULL]&&confirmed?0:1;
}

static int runReadback(NSString *configuration,NSString *resultPath) {
    @autoreleasepool {
        NSDictionary *config=readJSON(configuration);
        NSArray *windows=config[@"windows"],*original=config[@"originalSpaceInventory"];
        NSArray *originalManaged=config[@"originalManagedDesktopTopology"];
        NSString *mode=config[@"mode"];
        NSDictionary *worker=config[@"worker"];
        BOOL held=[mode isEqual:@"held"],homeMode=[mode isEqual:@"home"];
        if((!held&&!homeMode)||![windows isKindOfClass:NSArray.class]||windows.count!=3||
           ![original isKindOfClass:NSArray.class]||!original.count||
           (homeMode&&(![originalManaged isKindOfClass:NSArray.class]||!originalManaged.count))||
           ![[NSUUID alloc]initWithUUIDString:config[@"nonce"]])return 2;
        if(worker && (![worker isKindOfClass:NSDictionary.class]||[worker[@"pid"] intValue]<=1||
            [worker[@"pid"] intValue]==getpid()||![worker[@"birth"] unsignedLongLongValue]||
            ![worker[@"executable"] isKindOfClass:NSString.class]))return 2;
        NSMutableSet *numbers=[NSMutableSet set],*owners=[NSMutableSet set];NSUInteger visible=0;
        for(NSDictionary *target in windows) {
            NSArray *frame=target[@"frame"];uint64_t expected=[target[@"expectedSpace"] unsignedLongLongValue];
            uint64_t originalHome=[target[@"home"] unsignedLongLongValue];BOOL shown=[target[@"expectedOnScreen"] boolValue];
            if(![frame isKindOfClass:NSArray.class]||frame.count!=4||!expected||!originalHome||
               ![target[@"executable"] isKindOfClass:NSString.class]||![original containsObject:@(originalHome)]||
               [target[@"pid"] intValue]<=1||![target[@"birth"] unsignedLongLongValue]||![target[@"number"] unsignedIntValue])return 2;
            if((homeMode||shown)?expected!=originalHome:[original containsObject:@(expected)])return 2;
            [numbers addObject:target[@"number"]];[owners addObject:target[@"pid"]];visible+=shown?1:0;
        }
        if(numbers.count!=3||owners.count!=2||visible!=(held?1:3))return 2;
        NSNumber *exited=config[@"exitedWindow"];
        if(exited) {
            if(!homeMode||![exited isKindOfClass:NSNumber.class]||![numbers containsObject:exited])return 2;
            NSNumber *owner=nil; NSUInteger ownerWindows=0;
            for(NSDictionary *target in windows)if([exited isEqual:target[@"number"]])owner=target[@"pid"];
            for(NSDictionary *target in windows)if([owner isEqual:target[@"pid"]])ownerWindows++;
            if(ownerWindows!=1)return 2;
        }
        connection=np_stage_connection();NSMutableArray *samples=[NSMutableArray array];
        NSDictionary *last=@{};double deadline=NSProcessInfo.processInfo.systemUptime+MAX(1,MIN(25,[config[@"seconds"] doubleValue]));
        BOOL matched=NO;
        do {
            NSArray *managedBefore=homeMode?managedDesktopTopology():nil;
            NSMutableArray *rows=[NSMutableArray array];BOOL valid=YES;
            for(NSDictionary *target in windows) {
                NSDictionary *row=[exited isEqual:target[@"number"]]?observeExitedFixture(target):
                    observe(target,[target[@"expectedSpace"] unsignedLongLongValue],
                                          [target[@"expectedOnScreen"] boolValue]);
                [rows addObject:row];valid=valid&&[row[@"verified"] boolValue];
            }
            NSArray *inventory=allSpaces();BOOL inventoryRestored=[inventory isEqual:original];
            NSArray *managedAfter=homeMode?managedDesktopTopology():nil;
            BOOL managedRestored=homeMode&&[managedBefore isEqual:originalManaged]&&[managedAfter isEqual:originalManaged];
            BOOL hostUnchanged=!held||ownerMatches(config[@"host"]);
            NSMutableDictionary *workerState=[@{@"requested":@(worker!=nil)} mutableCopy];BOOL workerConfirmed=YES;
            if(worker) {
                struct proc_bsdinfo info={0};errno=0;
                int read=proc_pidinfo([worker[@"pid"] intValue],PROC_PIDTBSDINFO,0,&info,sizeof(info));
                int error=errno;BOOL stamped=read==sizeof(info)&&info.pbi_pid==[worker[@"pid"] unsignedIntValue]&&
                    info.pbi_uid==getuid()&&info.pbi_start_tvsec>0&&info.pbi_start_tvusec<1000000;
                uint64_t started=stamped?info.pbi_start_tvsec*1000000+info.pbi_start_tvusec:0;
                BOOL live=stamped&&started==[worker[@"birth"] unsignedLongLongValue]&&ownerMatches(worker);
                BOOL gone=(read<=0&&error==ESRCH)||(stamped&&started!=[worker[@"birth"] unsignedLongLongValue]);
                workerConfirmed=held?live:gone;
                [workerState addEntriesFromDictionary:@{@"pid":worker[@"pid"],@"birth":worker[@"birth"],
                    @"readBytes":@(read),@"readErrno":@(error),@"observedBirth":@(started),@"originalIdentityLive":@(live),
                    @"originalIdentityGone":@(gone),@"verified":@(workerConfirmed)}];
            }
            // Global selector-15 inventory also contains private system/AppKit
            // Spaces outside the user's managed desktops. Preserve its exact
            // comparison as a fact, while returning the original navigation,
            // windows and worker is the actual product contract.
            valid=valid&&inventory!=nil&&(!homeMode||managedRestored)&&hostUnchanged&&workerConfirmed;
            NSMutableDictionary *sample=[@{@"uptime":@(NSProcessInfo.processInfo.systemUptime),@"windows":rows,
                   @"observedSpaceInventory":inventory?:NSNull.null,@"originalInventoryRestored":@(inventoryRestored),@"hostUnchanged":@(hostUnchanged),
                   @"worker":workerState,@"verified":@(valid)} mutableCopy];
            if(homeMode)[sample addEntriesFromDictionary:@{@"managedBefore":managedBefore?:NSNull.null,
                @"managedAfter":managedAfter?:NSNull.null,@"originalManagedTopologyRestored":@(managedRestored)}];
            last=sample;
            if(valid)[samples addObject:last];else [samples removeAllObjects];
            if(samples.count==2){matched=YES;break;}
            pump(.06);
        } while(NSProcessInfo.processInfo.systemUptime<deadline);
        NSMutableDictionary *report=[@{@"schema":@1,@"nonce":config[@"nonce"],@"mode":mode,
            @"status":matched?@"INDEPENDENT_READBACK_PASS":@"UNKNOWN",@"windowWrites":@0,
            @"observations":matched?samples:@[last],@"cleanup":[NSNumber numberWithBool:homeMode&&matched],
            @"qualificationGranted":@NO} mutableCopy];
        if(![last[@"originalInventoryRestored"] boolValue]&&[config[@"diagnoseInventoryDelta"] isEqual:@YES]) {
            NSArray *opening=allSpaces();
            NSMutableArray *details=[NSMutableArray array];
            if(opening)for(NSNumber *sid in [NSOrderedSet orderedSetWithArray:opening]){
                if([original containsObject:sid]||details.count>=8)continue;
                uint64_t members[8192];int32_t type=0;
                int kind=np_stage_space_type(connection,sid.unsignedLongLongValue,&type);
                int count=np_stage_occupants(connection,sid.unsignedLongLongValue,members,8192);
                NSMutableArray *enrolled=[NSMutableArray array];
                for(int i=0;i<count;i++)if([numbers containsObject:@(members[i])])[enrolled addObject:@(members[i])];
                NSMutableDictionary *detail=[@{@"space":sid,@"typeRead":@(kind),@"type":kind==1?@(type):NSNull.null,
                    @"occupantCountRead":@(count),@"enrolledOccupants":count>=0?enrolled:NSNull.null} mutableCopy];
                NSDictionary *env=NSProcessInfo.processInfo.environment;
                if([env[@"GITHUB_ACTIONS"] isEqual:@"true"]&&[env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]&&
                   [env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"]&&count>=0&&count<=64){
                    NSArray *openingOccupants=rapidNumbers(members,count);
                    NSMutableArray *occupantOwners=[NSMutableArray array];
                    for(NSNumber *number in openingOccupants)[occupantOwners addObject:rapidOccupantOwner(number,windows)];
                    int remaining=np_stage_occupants(connection,sid.unsignedLongLongValue,members,8192);
                    detail[@"openingOccupants"]=openingOccupants;detail[@"owners"]=occupantOwners;
                    detail[@"closingOccupants"]=rapidNumbers(members,remaining);
                }
                [details addObject:detail];
            }
            NSArray *closing=allSpaces();
            report[@"unmatchedInventoryDiagnostic"]=@{@"opening":opening?:NSNull.null,@"closing":closing?:NSNull.null,
                @"sameAsFailedObservation":@([opening isEqual:last[@"observedSpaceInventory"]]&&[opening isEqual:closing]),
                @"extraDetails":details,@"windowWrites":@0};
        }
        NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
        BOOL saved=data&&[data writeToFile:resultPath options:NSDataWritingAtomic error:NULL];
        return matched&&saved?0:1;
    }
}

#include "platform-foreign-probe.inc"
#include "r4-press.inc"

int main(int argc,const char **argv) {
    @autoreleasepool {
        if(argc==4&&!strcmp(argv[1],"--read-exited-controls"))return readExitedControls(@(argv[2]),@(argv[3]));
        if(argc==4&&!strcmp(argv[1],"--readback"))return runReadback(@(argv[2]),@(argv[3]));
        BOOL inspect=argc==3&&!strcmp(argv[1],"--inspect-context");
        BOOL platformOnly=argc==3&&!strcmp(argv[1],"--platform-only");
        BOOL pressR4=argc==4&&!strcmp(argv[1],"--press-r4");
        BOOL observeR4=argc==4&&!strcmp(argv[1],"--observe-r4-sidebar");
        if(argc!=2&&!inspect&&!platformOnly&&!pressR4&&!observeR4)return 2;
        NSString *configuration=@(argv[(inspect||platformOnly||pressR4||observeR4)?2:1]);
        NSString *originalConfiguration=(pressR4||observeR4)?@(argv[3]):nil;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        // AppKit's real application loop is required by the production canary's
        // focus and window lifecycle checks. A manually pumped NSRunLoop leaves
        // NSApplication.isRunning false and does not exercise the same contract.
        // The scenario waits for Rust worker receipts. Keep it off the main GCD
        // queue so AppKit callbacks submitted by the engine can actually run.
        dispatch_async(dispatch_get_main_queue(), ^{
            // Schedule only the worker here, then release the main queue. This
            // proves NSApp.run started without occupying its AppKit callbacks.
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                int result=inspect?inspectContext(configuration):(platformOnly?runPlatformForeignProbe(configuration):
                    ((pressR4||observeR4)?runR4Control(configuration,originalConfiguration,observeR4):runScenario(configuration)));
                dispatch_async(dispatch_get_main_queue(), ^{ exit(result); });
            });
        });
        [NSApp run];
        return 2;
    }
}
