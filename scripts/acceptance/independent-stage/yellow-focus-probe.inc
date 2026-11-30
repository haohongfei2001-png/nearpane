// Runs inside the separate acceptance Controller. No observation in this file
// is a Host witness or authorizes a product operation.
static double yellowNow(void) { return NSProcessInfo.processInfo.systemUptime; }

// Extract only run-bound fields. A stale or incomplete heartbeat is unknown.
static NSDictionary *yellowFixture(NSDictionary *target) {
    NSDictionary *s=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    NSUInteger i=[target[@"index"] unsignedIntegerValue];NSArray *windows=s[@"windows"];
    if(![s[@"nonce"] isEqual:runNonce]||![s[@"pid"] isEqual:target[@"pid"]]||
       ![s[@"birth"] isEqual:target[@"birth"]]||!ownerMatches(target)||i>=windows.count)return nil;
    NSDictionary *w=windows[i];
    if(![w[@"number"] isEqual:target[@"number"]]||![w[@"index"] isEqual:target[@"index"]])return nil;
    double age=yellowNow()-[s[@"uptime"] doubleValue];
    if(age<0||age>.3)return nil;
    for(NSString *k in @[@"applicationActive",@"uptime",@"probeEventMarker",@"probeAppKeyDownCount",@"probeUnassignedKeyDownCount"])
        if(![s[k] isKindOfClass:NSNumber.class])return nil;
    for(NSString *k in @[@"main",@"key",@"firstResponderIsDocumentInput",@"probeKeyDownCount",@"miniaturized"])
        if(![w[k] isKindOfClass:NSNumber.class])return nil;
    if(!w[@"firstResponderClass"])return nil;
    return @{@"pid":s[@"pid"],@"birth":s[@"birth"],@"uptime":s[@"uptime"],@"number":w[@"number"],
             @"active":s[@"applicationActive"],@"key":w[@"key"],@"main":w[@"main"],@"visible":w[@"visible"]?:NSNull.null,
             @"firstResponderClass":w[@"firstResponderClass"],@"firstResponderIsDocumentInput":w[@"firstResponderIsDocumentInput"],
             @"miniaturized":w[@"miniaturized"],@"windowCount":w[@"probeKeyDownCount"],@"appCount":s[@"probeAppKeyDownCount"],
             @"unassignedCount":s[@"probeUnassignedKeyDownCount"],@"marker":s[@"probeEventMarker"]};
}

typedef AXError (*YellowNumberReader)(AXUIElementRef,CGWindowID *);
static NSDictionary *yellowProcess(pid_t pid) {
    struct proc_bsdinfo p={0};errno=0;
    int bytes=pid>1?proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&p,sizeof(p)):0,error=errno;
    BOOL valid=bytes==sizeof(p)&&p.pbi_pid==(uint32_t)pid&&p.pbi_uid==getuid()&&
        p.pbi_start_tvsec>0&&p.pbi_start_tvusec<1000000;
    return @{@"pid":@(pid),@"bytes":@(bytes),@"errno":@(error),@"birth":@(valid?p.pbi_start_tvsec*1000000+p.pbi_start_tvusec:0)};
}
static NSDictionary *yellowVisibleFocus(CGWindowID number,pid_t pid,uint64_t stamp) {
    NPStageWindow cg={0};int read=np_stage_window(number,&cg);
    uint64_t spaces[128],members[8192];
    int count=np_stage_membership(connection,number,spaces,128),occupants=np_stage_occupants(connection,home.id,members,8192);
    BOOL listed=NO;for(int i=0;i<occupants;i++)if(members[i]==number)listed=YES;
    BOOL visible=read==1&&cg.onboard==1&&cg.layer_zero==1&&cg.pid==pid&&cg.birth==stamp&&count==1&&spaces[0]==home.id&&listed;
    return @{@"cgRead":@(read),@"onscreen":@(cg.onboard),@"pid":@(cg.pid),@"birth":@(cg.birth),@"windowSpaceCount":@(count),
        @"space":count==1?@(spaces[0]):NSNull.null,@"homeOccupantCount":@(occupants),@"homeListsWindow":@(listed),@"visible":@(visible)};
}
static NSDictionary *yellowFront(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader numberReader) {
    pid_t pid=frontmostApplication().processIdentifier;NSDictionary *opening=yellowProcess(pid);uint64_t started=[opening[@"birth"] unsignedLongLongValue];
    AXUIElementRef app=started?AXUIElementCreateApplication(pid):NULL;CFTypeRef value=NULL;
    AXError timeout=app?AXUIElementSetMessagingTimeout(app,.10):kAXErrorFailure;
    AXError read=timeout==kAXErrorSuccess?AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&value):kAXErrorFailure;
    BOOL element=read==kAXErrorSuccess&&value&&CFGetTypeID(value)==AXUIElementGetTypeID();
    pid_t owner=0;CGWindowID number=0;
    AXError ownerRead=element?AXUIElementGetPid((AXUIElementRef)value,&owner):kAXErrorFailure;
    AXError numberRead=element?numberReader((AXUIElementRef)value,&number):kAXErrorFailure;
    BOOL equal=element&&CFEqual(value,receiver);
    CFArrayRef names=NULL;AXError namesRead=kAXErrorFailure;
    if(read==kAXErrorNoValue&&!value)namesRead=AXUIElementCopyAttributeNames(app,&names);
    BOOL supported=namesRead==kAXErrorSuccess&&[(__bridge NSArray *)names containsObject:(__bridge NSString *)kAXFocusedWindowAttribute];
    BOOL exact=ownerRead==kAXErrorSuccess&&owner==pid&&numberRead==kAXErrorSuccess&&number!=0;
    BOOL targetIdentity=pid==[target[@"pid"] intValue]&&started==[target[@"birth"] unsignedLongLongValue]&&number==[target[@"number"] unsignedIntValue];
    NSDictionary *otherVisible=exact&&!targetIdentity?yellowVisibleFocus(number,pid,started):nil;
    NSDictionary *closing=yellowProcess(frontmostApplication().processIdentifier);
    BOOL known=started&&[opening[@"pid"] isEqual:closing[@"pid"]]&&[opening[@"birth"] isEqual:closing[@"birth"]]&&
        ((exact&&equal==targetIdentity&&(targetIdentity||[otherVisible[@"visible"] boolValue]))||supported);
    NSDictionary *row=@{@"workspacePID":@(pid),@"workspaceBirth":@(started),@"focusedWindowRead":@(read),
        @"openingProcess":opening,@"closingProcess":closing,@"otherFocusedWindowPhysical":otherVisible?:NSNull.null,
        @"timeoutSet":@(timeout),@"focusPIDRead":@(ownerRead),@"focusPID":@(owner),@"focusNumberRead":@(numberRead),
        @"focusNumber":@(number),@"sameOriginalAXObject":@(equal),@"attributeNamesRead":@(namesRead),
        @"confirmedAXNoValue":@(supported),@"known":@(known)};
    if(names)CFRelease(names);if(value)CFRelease(value);if(app)CFRelease(app);
    return row;
}
static NSDictionary *yellowReceiver(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    pid_t pid=0;CGWindowID number=0;
    AXError pidRead=AXUIElementGetPid(receiver,&pid),numberRead=reader(receiver,&number);
    CFTypeRef min=NULL,pos=NULL,size=NULL;
    AXError minRead=AXUIElementCopyAttributeValue(receiver,kAXMinimizedAttribute,&min);
    AXError posRead=AXUIElementCopyAttributeValue(receiver,kAXPositionAttribute,&pos);
    AXError sizeRead=AXUIElementCopyAttributeValue(receiver,kAXSizeAttribute,&size);
    CGPoint point={0};CGSize dims={0};
    BOOL hasFrame=posRead==kAXErrorSuccess&&pos&&CFGetTypeID(pos)==AXValueGetTypeID()&&AXValueGetValue((AXValueRef)pos,kAXValueCGPointType,&point)&&
        sizeRead==kAXErrorSuccess&&size&&CFGetTypeID(size)==AXValueGetTypeID()&&AXValueGetValue((AXValueRef)size,kAXValueCGSizeType,&dims);
    NSArray *f=@[@(point.x),@(point.y),@(dims.width),@(dims.height)];BOOL frameOK=hasFrame;
    for(NSUInteger i=0;i<4;i++)frameOK=frameOK&&isfinite([f[i] doubleValue])&&fabs([f[i] doubleValue]-[target[@"frame"][i] doubleValue])<=1;
    BOOL miniKnown=minRead==kAXErrorSuccess&&min&&CFGetTypeID(min)==CFBooleanGetTypeID();
    BOOL mini=miniKnown&&CFBooleanGetValue(min);
    NSDictionary *row=@{@"pidRead":@(pidRead),@"pid":@(pid),@"numberRead":@(numberRead),@"number":@(number),
        @"originalIdentity":@(pidRead==kAXErrorSuccess&&pid==[target[@"pid"] intValue]&&numberRead==kAXErrorSuccess&&
            number==[target[@"number"] unsignedIntValue]&&ownerMatches(target)),
        @"process":yellowProcess([target[@"pid"] intValue]),@"positionRead":@(posRead),@"sizeRead":@(sizeRead),@"frame":(hasFrame&&isfinite(point.x)&&isfinite(point.y)&&isfinite(dims.width)&&isfinite(dims.height))?f:NSNull.null,@"frameMatches":@(frameOK),
        @"minimizedRead":@(minRead),@"minimized":miniKnown?@(mini):NSNull.null,
        @"verified":@(pidRead==kAXErrorSuccess&&pid==[target[@"pid"] intValue]&&numberRead==kAXErrorSuccess&&
                     number==[target[@"number"] unsignedIntValue]&&frameOK&&miniKnown&&!mini&&ownerMatches(target))};
    if(min)CFRelease(min);if(pos)CFRelease(pos);if(size)CFRelease(size);return row;
}
static NSDictionary *yellowSample(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    double start=yellowNow();uint64_t e=0,homeWindows[8192];NPStageDesktop desktops[512];
    int n=np_stage_desktops(connection,desktops,512),current=0;BOOL homeCurrent=NO;
    for(int i=0;i<n;i++)if(!desktops[i].kind&&desktops[i].current){
        current++;homeCurrent=desktops[i].id==home.id&&!memcmp(desktops[i].uuid,home.uuid,16)&&!memcmp(desktops[i].display,home.display,16);
    }
    int occupants=np_stage_occupants(connection,home.id,homeWindows,8192);
    BOOL allHidden=YES;NSMutableArray *rows=[NSMutableArray array];
    for(NSDictionary *other in targets) {
        uint64_t park=[other[@"parking"] unsignedLongLongValue];
        NSDictionary *row=observe(other,park,NO);BOOL listed=NO;
        for(int i=0;i<occupants;i++)if(homeWindows[i]==[other[@"number"] unsignedIntValue])listed=YES;
        [rows addObject:@{@"read":row,@"homeListsWindow":@(listed)}];
        allHidden=allHidden&&park&&park!=home.id&&!listed&&[row[@"verified"] boolValue];
    }
    NSDictionary *original=yellowReceiver(target,receiver,reader),*fixture=yellowFixture(target);
    NSDictionary *front=yellowFront(target,receiver,reader);
    BOOL physical=np_engine_epoch(engine,&e)==NP_OK&&e==epoch&&current==1&&homeCurrent&&occupants>=0&&allHidden&&
        [original[@"verified"] boolValue]&&fixture;
    BOOL valid=physical&&[front[@"known"] boolValue];
    return @{@"start":@(start),@"end":@(yellowNow()),@"epoch":@(e),@"physical":rows,@"homeCurrent":@(homeCurrent&&current==1),
             @"physicalComplete":@(physical),@"homeOccupantCount":@(occupants),@"originalReceiver":original,@"fixture":fixture?:NSNull.null,@"front":front,@"complete":@(valid)};
}

static NSArray *yellowCounts(void) {
    NSMutableArray *rows=[NSMutableArray array];
    for(NSDictionary *target in targets){
        NSDictionary *state=yellowFixture(target);if(!state)return nil;
        [rows addObject:state];
    }
    return rows;
}
static BOOL yellowKeyFront(NSDictionary *front,NSDictionary *target,BOOL noFocusedWindow) {
    return [front[@"known"] boolValue]&&[front[@"workspacePID"] isEqual:target[@"pid"]]&&
        [front[@"workspaceBirth"] isEqual:target[@"birth"]]&&
        [front[noFocusedWindow?@"confirmedAXNoValue":@"sameOriginalAXObject"] boolValue];
}
static NSDictionary *sendYellowKey(NSDictionary *target,BOOL hidden,BOOL noFocusedWindow,AXUIElementRef receiver,YellowNumberReader reader) {
    NSArray *before=yellowCounts();NSDictionary *front=yellowFront(target,receiver,reader);
    uint64_t marker=INT64_C(0x4E50000000000000)|strtoull([runNonce substringToIndex:8].UTF8String,NULL,16);
    BOOL scoped=before.count==targets.count && fixtureConsoleAvailable()&&CGPreflightPostEventAccess()&&
        yellowKeyFront(front,target,noFocusedWindow);
    for(NSDictionary *row in before)scoped=scoped&&[row[@"marker"] unsignedLongLongValue]==marker;
    NSDictionary *endpoint=hidden?yellowSample(target,receiver,reader):observe(target,home.id,YES);
    scoped=scoped&&[endpoint[hidden?@"complete":@"verified"] boolValue];
    if(hidden)scoped=scoped&&yellowKeyFront(endpoint[@"front"],target,noFocusedWindow);
    if(!scoped)return @{@"sent":@NO,@"front":front,@"endpoint":endpoint};
    CGEventSourceRef src=CGEventSourceCreate(kCGEventSourceStatePrivate);
    CGEventRef down=src?CGEventCreateKeyboardEvent(src,79,true):NULL,up=src?CGEventCreateKeyboardEvent(src,79,false):NULL;
    BOOL sent=down&&up;
    double posted=yellowNow();
    if(sent)for(id event in @[(__bridge id)down,(__bridge id)up]){
        CGEventRef e=(__bridge CGEventRef)event;CGEventSetFlags(e,0);
        CGEventSetIntegerValueField(e,kCGEventSourceUserData,(int64_t)marker);CGEventPost(kCGSessionEventTap,e);
    }
    if(up)CFRelease(up);if(down)CFRelease(down);if(src)CFRelease(src);
    // Allow both fixture processes to publish after AppKit dispatch. Zero
    // without positive application-level delivery is never a negative control.
    pump(.35);
    NSArray *after=yellowCounts();BOOL fresh=after&&before;
    NSInteger appHits=0,unassigned=0;NSMutableSet *pids=[NSMutableSet set];NSMutableArray *received=[NSMutableArray array];
    for(NSUInteger i=0;i<after.count;i++) {
        NSDictionary *a=after[i],*b=before[i];
        fresh=fresh&&[a[@"uptime"] doubleValue]>posted&&[a[@"uptime"] doubleValue]>[b[@"uptime"] doubleValue];
        NSInteger diff=[a[@"windowCount"] integerValue]-[b[@"windowCount"] integerValue];
        fresh=fresh&&(diff==0||diff==1);if(diff==1)[received addObject:a[@"number"]];
        if(![pids containsObject:a[@"pid"]]) {
            [pids addObject:a[@"pid"]];
            NSInteger app=[a[@"appCount"] integerValue]-[b[@"appCount"] integerValue];
            NSInteger loose=[a[@"unassignedCount"] integerValue]-[b[@"unassignedCount"] integerValue];
            fresh=fresh&&app>=0&&app<=1&&loose>=0&&loose<=app;
            appHits+=app;unassigned+=loose;
        }
    }
    NSDictionary *closing=hidden?yellowSample(target,receiver,reader):observe(target,home.id,YES);
    BOOL stable=[closing[hidden?@"complete":@"verified"] boolValue];
    if(hidden)stable=stable&&(yellowKeyFront(closing[@"front"],target,noFocusedWindow)||
        (noFocusedWindow&&yellowKeyFront(closing[@"front"],target,NO)));
    BOOL verified=sent&&fresh&&stable&&appHits==1&&received.count<=1;
    return @{@"sent":@(sent),@"timestamp":@(posted),@"before":before,@"after":after?:@[],@"receiverWindows":received,
        @"appDeliveries":@(appHits),@"appUnassignedDeliveries":@(unassigned),@"preInputPhysical":endpoint,@"postInputPhysical":closing,
        @"verified":@(verified)};
}

static NSDictionary *yellowAXMain(AXUIElementRef receiver) {
    CFTypeRef value=NULL;
    AXError code=AXUIElementCopyAttributeValue(receiver,kAXMainAttribute,&value);
    BOOL known=code==kAXErrorSuccess&&value&&CFGetTypeID(value)==CFBooleanGetTypeID();
    NSDictionary *row=@{@"read":@(code),@"known":@(known),@"main":known?@(CFBooleanGetValue(value)):NSNull.null};
    if(value)CFRelease(value);
    return row;
}
// Separate experiment on the same retained fixture receiver after a verified
// hidden key delivery. No other app/window is chosen as the focus destination.
static NSDictionary *yellowResignMain(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    NSMutableDictionary *test=[@{@"outcome":@"preconditionUnconfirmed",@"writeAttempted":@NO,
        @"usedForRetirement":@NO} mutableCopy];
    NSDictionary *main=yellowAXMain(receiver);
    Boolean settable=false;
    AXError canSet=AXUIElementIsAttributeSettable(receiver,kAXMainAttribute,&settable);
    test[@"beforeAXMain"]=main;test[@"settableRead"]=@(canSet);test[@"settable"]=@(settable);
    NSDictionary *prior=yellowSample(target,receiver,reader);
    test[@"beforeWrite"]=prior;
    if(![prior[@"complete"] boolValue]||!yellowKeyFront(prior[@"front"],target,NO)||!fixtureConsoleAvailable())return test;
    if([main[@"read"] intValue]==kAXErrorAttributeUnsupported||canSet==kAXErrorAttributeUnsupported||
       (canSet==kAXErrorSuccess&&!settable)) {test[@"outcome"]=@"originalAXMainNotWritable";return test;}
    if(![main[@"known"] boolValue]||canSet!=kAXErrorSuccess)return test;
    test[@"writeAttempted"]=@YES;test[@"writeStart"]=@(yellowNow());
    AXError write=AXUIElementSetAttributeValue(receiver,kAXMainAttribute,kCFBooleanFalse);
    double ended=yellowNow();test[@"writeEnd"]=@(ended);test[@"writeCode"]=@(write);
    // Wait only for two diagnostic fixture heartbeats on the post-write side.
    // This clock is independent of the already expired retirement ticket.
    pump(.10);
    NSDictionary *first=yellowSample(target,receiver,reader);
    test[@"firstAfterWrite"]=first;
    test[@"afterAXMain"]=yellowAXMain(receiver);
    pump(.10);
    NSDictionary *second=yellowSample(target,receiver,reader);
    test[@"secondAfterWrite"]=second;
    if(![first[@"complete"] boolValue]||![second[@"complete"] boolValue]||
       [first[@"fixture"][@"uptime"] doubleValue]<=ended||
       [second[@"fixture"][@"uptime"] doubleValue]<=[first[@"fixture"][@"uptime"] doubleValue]) {
        test[@"outcome"]=@"postWriteEvidenceIncomplete";return test;
    }
    if(write!=kAXErrorSuccess){test[@"outcome"]=@"AXMainWriteReturnedError";return test;}
    if(yellowKeyFront(first[@"front"],target,NO)&&yellowKeyFront(second[@"front"],target,NO)) {
        test[@"outcome"]=@"originalHiddenAXFocusRetainedAfterWrite";return test;
    }
    // After a focus change a session key is permissible only when both reads
    // positively identify the original fixture as frontmost with no AX window.
    if(!yellowKeyFront(first[@"front"],target,YES)||!yellowKeyFront(second[@"front"],target,YES)) {
        test[@"outcome"]=@"focusChangedWithoutScopedInputDestination";return test;
    }
    NSDictionary *routing=sendYellowKey(target,YES,YES,receiver,reader);
    test[@"afterWriteRouting"]=routing;
    test[@"outcome"]=@"postWriteKeyboardRoutingUnknown";
    if([routing[@"verified"] boolValue]) {
        if([routing[@"receiverWindows"] isEqual:@[target[@"number"]]])test[@"outcome"]=@"originalHiddenWindowStillReceivedKey";
        else if([routing[@"receiverWindows"] count])test[@"outcome"]=@"otherHiddenWindowReceivedKey";
        else if([routing[@"appUnassignedDeliveries"] integerValue]==1)
            test[@"outcome"]=@"fixtureAppReceivedKeyWithoutDocumentAfterAXMainWrite";
    }
    return test;
}

// The full Host trace placed the HIDE submit 616.7ms after the actual
// minimize notice. Preserve that pre-submit observation interval separately
// from the original operation budget. Both endpoints must prove the same
// native minimize, home, original receiver and process.
static NSDictionary *yellowAtHomeMinimized(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    double start=yellowNow();
    NSDictionary *front=yellowFront(target,receiver,reader),*original=yellowReceiver(target,receiver,reader);
    uint64_t spaces[128],members[8192];uint32_t wid=[target[@"number"] unsignedIntValue];
    int forward=np_stage_membership(connection,wid,spaces,128),reverse=np_stage_occupants(connection,home.id,members,8192);
    BOOL listed=NO;for(int i=0;i<reverse;i++)if(members[i]==wid)listed=YES;
    NPStageWindow cg={0};int read=np_stage_window(wid,&cg);BOOL surface=read==0;
    if(read==1){
        surface=cg.pid==[target[@"pid"] intValue]&&cg.birth==[target[@"birth"] unsignedLongLongValue]&&cg.layer_zero==1&&!cg.onboard;
        for(NSUInteger i=0;i<4;i++)surface=surface&&isfinite(cg.rect[i])&&fabs(cg.rect[i]-[target[@"frame"][i] doubleValue])<=1;
    }
    NSDictionary *fixture=yellowFixture(target);
    BOOL valid=surface&&forward==1&&spaces[0]==home.id&&listed&&[original[@"originalIdentity"] boolValue]&&
        [original[@"frameMatches"] boolValue]&&[original[@"minimized"] isEqual:@YES]&&[fixture[@"miniaturized"] isEqual:@YES];
    return @{@"start":@(start),@"end":@(yellowNow()),@"front":front,@"originalReceiver":original,@"fixture":fixture?:NSNull.null,
             @"cgRead":@(read),@"cgOnScreen":read==1?@(cg.onboard):NSNull.null,@"homeListsWindow":@(listed),
             @"homeOccupantCount":@(reverse),@"windowSpaceCount":@(forward),@"space":forward==1?@(spaces[0]):NSNull.null,@"verified":@(valid)};
}

// App-level accessibility setter. Both phases use the original nonce-bound
// application; no destination is supplied to an activation API.
static NSDictionary *yellowAppState(NSDictionary *target,AXUIElementRef app,AXUIElementRef original,YellowNumberReader reader) {
    CFTypeRef value=NULL,focused=NULL;
    pid_t pid=0;CGWindowID number=0;
    AXError appPID=AXUIElementGetPid(app,&pid);
    AXError active=AXUIElementCopyAttributeValue(app,kAXFrontmostAttribute,&value);
    BOOL known=active==kAXErrorSuccess&&value&&CFGetTypeID(value)==CFBooleanGetTypeID();
    AXError focusRead=AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&focused);
    BOOL element=focusRead==kAXErrorSuccess&&focused&&CFGetTypeID(focused)==AXUIElementGetTypeID();
    AXError numberRead=element?reader((AXUIElementRef)focused,&number):kAXErrorFailure;
    NSDictionary *row=@{@"appPIDRead":@(appPID),@"appPID":@(pid),
        @"originalOwner":@(appPID==kAXErrorSuccess&&pid==[target[@"pid"] intValue]&&ownerMatches(target)),
        @"frontmostRead":@(active),@"frontmost":known?@(CFBooleanGetValue(value)):NSNull.null,
        @"focusedWindowRead":@(focusRead),@"focusedNumberRead":@(numberRead),@"focusedWindow":numberRead==kAXErrorSuccess?@(number):NSNull.null,
        @"sameOriginalAXObject":@(element&&CFEqual(original,focused))};
    if(value)CFRelease(value);if(focused)CFRelease(focused);return row;
}
static NSDictionary *yellowRelinquishSnapshot(NSDictionary *target,BOOL mini,AXUIElementRef app,AXUIElementRef receiver,YellowNumberReader reader) {
    NSDictionary *physical=mini?yellowAtHomeMinimized(target,receiver,reader):yellowSample(target,receiver,reader);
    NSMutableArray *bystanders=[NSMutableArray array];
    BOOL valid=[physical[mini?@"verified":@"physicalComplete"] boolValue];
    if(mini)for(NSDictionary *other in targets)if(target!=other){
        NSDictionary *otherState=observe(other,[other[@"parking"] unsignedLongLongValue],NO);
        [bystanders addObject:otherState];valid=valid&&[otherState[@"verified"] boolValue];
    }
    NSDictionary *owner=yellowAppState(target,app,receiver,reader);
    NSDictionary *close=yellowProcess(frontmostApplication().processIdentifier);
    NSDictionary *workspace=physical[@"front"][@"closingProcess"];
    BOOL stable=[workspace[@"birth"] unsignedLongLongValue]>0&&
        [workspace[@"pid"] isEqual:close[@"pid"]]&&[workspace[@"birth"] isEqual:close[@"birth"]]&&
        [workspace[@"pid"] isEqual:physical[@"front"][@"openingProcess"][@"pid"]]&&
        [workspace[@"birth"] isEqual:physical[@"front"][@"openingProcess"][@"birth"]];
    return @{@"physical":physical,@"bystanders":bystanders,@"originalOwnerAX":owner,@"workspace":close,
        @"valid":@(valid&&stable&&[owner[@"originalOwner"] boolValue]),@"end":@(yellowNow())};
}
static NSDictionary *yellowRelinquish(NSDictionary *target,BOOL mini,AXUIElementRef receiver,YellowNumberReader reader) {
    NSMutableDictionary *test=[@{@"phase":mini?@"separateFreshMinimizeBeforeClear":@"afterExpiredTicketAndHiddenKey",
        @"outcome":@"preconditionUnconfirmed",@"observed":@NO,@"issued":@NO,@"usedForRetirement":@NO,
        @"destinationSelected":@NO,@"afterWriteKeyboardEvents":@0} mutableCopy];
    AXUIElementRef raw=AXUIElementCreateApplication([target[@"pid"] intValue]);
    if(!raw)return test;
    __attribute__((objc_precise_lifetime)) id retained=CFBridgingRelease(raw);
    AXUIElementRef app=(__bridge AXUIElementRef)retained;
    if(AXUIElementSetMessagingTimeout(app,.15)!=kAXErrorSuccess)return test;
    Boolean writable=false;AXError permission=AXUIElementIsAttributeSettable(app,kAXFrontmostAttribute,&writable);
    NSDictionary *before=yellowRelinquishSnapshot(target,mini,app,receiver,reader);
    test[@"before"]=before;test[@"settableRead"]=@(permission);test[@"settable"]=@(writable);
    if(![before[@"valid"] boolValue]||!yellowKeyFront(before[@"physical"][@"front"],target,mini)||
       ![before[@"physical"][@"fixture"][@"active"] isEqual:@YES]||!fixtureConsoleAvailable())return test;
    if(permission==kAXErrorAttributeUnsupported||(permission==kAXErrorSuccess&&!writable)||
       [before[@"originalOwnerAX"][@"frontmostRead"] intValue]==kAXErrorAttributeUnsupported){
        test[@"outcome"]=@"originalAppAXFrontmostNotWritable";test[@"observed"]=@YES;return test;
    }
    if(permission!=kAXErrorSuccess||![before[@"originalOwnerAX"][@"frontmost"] isEqual:@YES]||
       !ownerMatches(target)||frontmostApplication().processIdentifier!=[target[@"pid"] intValue])return test;
    test[@"issued"]=@YES;test[@"start"]=@(yellowNow());
    AXError write=AXUIElementSetAttributeValue(app,kAXFrontmostAttribute,kCFBooleanFalse);
    double end=yellowNow();test[@"writeCode"]=@(write);test[@"end"]=@(end);
    NSMutableArray *samples=[NSMutableArray array];test[@"after"]=samples;
    // Passive, fixed observations of the system-selected destination. Never
    // send keyboard events, raise a replacement or clear the original focus.
    for(NSUInteger i=0;i<3;i++){pump(.15);[samples addObject:yellowRelinquishSnapshot(target,mini,app,receiver,reader)];}
    BOOL unchanged=YES,relinquished=YES;double heartbeat=end;
    for(NSDictionary *sample in samples){
        NSDictionary *fixture=sample[@"physical"][@"fixture"];
        if(![sample[@"valid"] boolValue]||[fixture[@"uptime"] doubleValue]<=heartbeat){
            test[@"outcome"]=@"postWriteEvidenceIncomplete";return test;
        }
        heartbeat=[fixture[@"uptime"] doubleValue];
        BOOL original=[sample[@"workspace"][@"pid"] isEqual:target[@"pid"]]&&[sample[@"workspace"][@"birth"] isEqual:target[@"birth"]];
        unchanged=unchanged&&original&&[fixture[@"active"] isEqual:@YES]&&[sample[@"originalOwnerAX"][@"frontmost"] isEqual:@YES];
        relinquished=relinquished&&!original&&[fixture[@"active"] isEqual:@NO]&&[sample[@"originalOwnerAX"][@"frontmost"] isEqual:@NO]&&
            [sample[@"workspace"][@"pid"] isEqual:samples.lastObject[@"workspace"][@"pid"]]&&
            [sample[@"workspace"][@"birth"] isEqual:samples.lastObject[@"workspace"][@"birth"]];
    }
    if(write!=kAXErrorSuccess){
        test[@"outcome"]=unchanged?@"setterReturnedErrorWithOriginalAppStillFront":@"setterReturnedErrorWithStateChange";
        test[@"observed"]=@(unchanged&&write!=kAXErrorCannotComplete);return test;
    }
    test[@"observed"]=@(unchanged||relinquished);
    test[@"outcome"]=unchanged?@"setterSucceededOriginalAppStillFront":(relinquished?@"systemSelectedAnotherFrontApplication":@"frontHandoffUnconfirmed");
    return test;
}
static NSDictionary *yellowHeartbeat(NSDictionary *target) {
    NSDictionary *s=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    BOOL bound=[s[@"nonce"] isEqual:runNonce]&&[s[@"pid"] isEqual:target[@"pid"]]&&[s[@"birth"] isEqual:target[@"birth"]];
    return @{@"read":@(yellowNow()),@"process":yellowProcess([target[@"pid"] intValue]),@"boundFile":@(bound),
             @"fixtureUptime":(bound?s[@"uptime"]:nil)?:NSNull.null,@"commandSequence":(bound?s[@"commandSequence"]:nil)?:NSNull.null};
}

static BOOL yellowOwnedReceipt(const NPRequest *request,const NPReceipt *receipt,uint32_t flags,uint64_t parking) {
    return receipt->epoch==epoch&&!memcmp(receipt->intent,request->intent,16)&&receipt->owned>0&&
        (receipt->flags&flags)==flags&&!(receipt->flags&NP_VISIBLE)&&receipt->native_id!=0&&receipt->native_id!=home.id&&
        (!parking||receipt->native_id==parking);
}
// Late reads and the unsampled interval remain explicit. This result only
// selects an independent post-deadline routing experiment. It cannot grant
// a retirement transaction or certify the focus at an unobserved instant.
static BOOL yellowRetainedEndpoint(NSArray *rows,double deadline,NSMutableDictionary *record) {
    NSUInteger count=0,retainedRun=0;double lastEnd=0,lastHeartbeat=0;
    for(NSDictionary *row in rows){
        double end=[row[@"end"] doubleValue];
        if(end>deadline)break;
        count++;lastEnd=end;
        if([row[@"complete"] boolValue]&&[row[@"front"][@"sameOriginalAXObject"] boolValue]&&
           [row[@"fixture"][@"miniaturized"] isEqual:@NO]){
            double heartbeat=[row[@"fixture"][@"uptime"] doubleValue];
            if(heartbeat>lastHeartbeat){retainedRun++;lastHeartbeat=heartbeat;}
        } else {retainedRun=0;lastHeartbeat=0;}
    }
    record[@"inTicketSampleCount"]=@(count);
    record[@"lastInTicketSampleEnd"]=count?@(lastEnd):NSNull.null;
    record[@"unobservedTailMS"]=count?@((deadline-lastEnd)*1000):NSNull.null;
    record[@"finalDistinctRetainedSamples"]=@(retainedRun);
    return retainedRun>=2;
}
static NSDictionary *yellowObserveRetirement(NSMutableDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    NSArray *beforeInventory=allSpaces();
    NPRequest r=windowRequest(target);NPReceipt receipt={0};
    r.timeout_ms=3000;target[@"attempted"]=@YES;writeCount++;
    NSMutableArray *heartbeats=[NSMutableArray array];__block double next=0;
    yellowPollHeartbeat=^{
        if(yellowNow()>=next){[heartbeats addObject:yellowHeartbeat(target)];next=yellowNow()+.100;}
    };
    double began=yellowNow(),deadline=began+(double)r.timeout_ms/1000;
    BOOL hidden=requestBefore(&r,NP_HIDE_MINIMIZED,@"yellow-focus/original-hide",&receipt,deadline)&&
        yellowOwnedReceipt(&r,&receipt,NP_HIDDEN|NP_OWNED,0);
    yellowPollHeartbeat=nil;
    uint64_t park=receipt.native_id;NSString *intent=[[NSUUID alloc] initWithUUIDBytes:r.intent].UUIDString;
    NSMutableDictionary *record=[@{@"began":@(began),@"deadline":@(deadline),@"originalIntent":intent,
        @"generation":generation.UUIDString,@"epoch":@(epoch),@"target":target[@"number"],@"pid":target[@"pid"],@"birth":target[@"birth"],
        @"lifetime":target[@"lifetime"],@"group":target[@"group"],@"member":target[@"member"],@"parking":@(park),
        @"originalHome":@(home.id),@"inFlightOwnerHeartbeats":heartbeats,@"hideStatus":@(receipt.status),@"hideDetail":@(receipt.detail),@"naturalConvergence":@NO,@"retainedAtObservedEndpoint":@NO} mutableCopy];
    if(!hidden){
        record[@"outcome"]=@"originalHideUnconfirmed";
        if(lastRequestFinished && receipt.status==NP_UNKNOWN && receipt.detail==231) {
            NSDictionary *first=yellowAtHomeMinimized(target,receiver,reader);
            pump(.100);
            NSDictionary *second=yellowAtHomeMinimized(target,receiver,reader);
            NSArray *afterInventory=allSpaces();
            NSUInteger expectedOwned=0;for(NSDictionary *other in targets)if(other!=target&&[other[@"hidden"] isEqual:@YES])expectedOwned++;
            BOOL protected=receipt.owned==expectedOwned && [beforeInventory isEqual:afterInventory] &&
                [first[@"verified"] boolValue] && [second[@"verified"] boolValue] &&
                yellowKeyFront(first[@"front"],target,YES) && yellowKeyFront(second[@"front"],target,YES) &&
                [second[@"fixture"][@"uptime"] doubleValue]>[first[@"fixture"][@"uptime"] doubleValue];
            for(NSDictionary *sample in @[first,second]) {
                NSDictionary *fixture=sample[@"fixture"];
                protected=protected && [fixture[@"active"] isEqual:@YES] &&
                    [fixture[@"key"] isEqual:@NO] && [fixture[@"main"] isEqual:@NO];
            }
            NSMutableArray *bystanders=[NSMutableArray array];
            for(NSDictionary *other in targets)if(other!=target) {
                BOOL visible=![other[@"hidden"] boolValue];
                NSDictionary *row=observe(other,visible?home.id:[other[@"parking"] unsignedLongLongValue],visible);
                [bystanders addObject:row];protected=protected && [row[@"verified"] boolValue];
            }
            record[@"guardedReturn"]=@{@"first":first,@"second":second,@"otherWindows":bystanders,
                @"beforeInventory":beforeInventory?:NSNull.null,@"afterInventory":afterInventory?:NSNull.null,
                @"nativeOwnedCount":@(receipt.owned),@"retired":@NO,@"verified":@(protected)};
            record[@"outcome"]=protected?@"nativeMinimizationPreservedWithoutHandoff":@"guardRefusalUnconfirmed";
        }
        // Diagnose the observed original AX transport failure once, only while
        // its process identity and original budget are still verifiable. A
        // failed native receipt is terminal irrespective of this observation.
        if(lastRequestFinished&&receipt.status==NP_UNKNOWN&&receipt.detail==230&&ownerMatches(target)&&yellowNow()<deadline-.7) {
            double start=yellowNow();
            NSDictionary *original=yellowReceiver(target,receiver,reader);
            record[@"failedHideDiagnostic"]=@{@"start":@(start),@"end":@(yellowNow()),@"originalReceiver":original,
                @"ownerHeartbeat":yellowHeartbeat(target),@"sameOriginalOwner":@(ownerMatches(target)),@"usedForAuthorization":@NO};
        }
        return record;
    }
    target[@"parking"]=@(park);target[@"hidden"]=@YES;
    NPRequest read=windowRequest(target);double remaining=deadline-yellowNow();
    if(remaining<=.001){record[@"outcome"]=@"noOriginalBudget";return record;}
    read.timeout_ms=(uint32_t)(remaining*1000);
    if(!requestBefore(&read,NP_READBACK,@"yellow-focus/original-readback",&receipt,deadline)||
       !yellowOwnedReceipt(&read,&receipt,NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID|NP_HIDDEN|NP_OWNED,park)){
        record[@"outcome"]=@"originalReadbackUnconfirmed";return record;
    }
    NSMutableArray *samples=[NSMutableArray array];record[@"samples"]=samples;
    NSUInteger retained=0,clear=0;NSDictionary *previous=nil;double previousClearHeartbeat=0;
    // Fixed, read-only diagnostic observations. No new hide, timeout, focus
    // write, or native grant. Never count a sample finishing after the budget.
    while(yellowNow()<deadline){
        NSDictionary *s=yellowSample(target,receiver,reader);
        if([s[@"end"] doubleValue]>deadline){
            record[@"readCompletingAfterDeadline"]=s;
            break;
        }
        [samples addObject:s];
        if(![s[@"complete"] boolValue]){record[@"outcome"]=@"incompleteEvidence";return record;}
        NSDictionary *front=s[@"front"];
        if([s[@"fixture"][@"miniaturized"] boolValue]){
            // An old owner heartbeat may straddle the worker receipt. It is
            // recorded but cannot supply an independent cleared-min sample.
            if([s[@"fixture"][@"uptime"] doubleValue]>=began && retained+clear>0){
                record[@"outcome"]=@"fixtureMinimizedAgain";return record;
            }
            pump(.04);continue;
        }
        if([front[@"sameOriginalAXObject"] boolValue]){retained++;clear=0;}
        else {
            BOOL anotherHidden=NO;
            for(NSDictionary *other in targets)if([other[@"pid"] isEqual:front[@"focusPID"]]&&[other[@"number"] isEqual:front[@"focusNumber"]])anotherHidden=YES;
            if(anotherHidden){record[@"outcome"]=@"differentHiddenMemberFocused";return record;}
            BOOL same=clear&&[front[@"workspacePID"] isEqual:previous[@"workspacePID"]]&&
                [front[@"workspaceBirth"] isEqual:previous[@"workspaceBirth"]]&&[front[@"focusNumber"] isEqual:previous[@"focusNumber"]];
            double heartbeat=[s[@"fixture"][@"uptime"] doubleValue];
            clear=same?(heartbeat>previousClearHeartbeat?clear+1:clear):1;
            previousClearHeartbeat=heartbeat;
            if(clear>=2&&retained){
                record[@"outcome"]=@"retainedFocusNaturallyClearedTwice";
                record[@"naturalConvergence"]=@(retained>0);return record;
            }
        }
        previous=front;
        pump(MIN(.040,MAX(0,deadline-yellowNow())));
    }
    BOOL retainedAtEnd=yellowRetainedEndpoint(samples,deadline,record);
    record[@"retainedAtObservedEndpoint"]=@(retainedAtEnd);
    record[@"outcome"]=retainedAtEnd?@"retainedAtLastOriginalTicketSample":
        (!retained&&clear>=2?@"retainedFocusNotReproduced":@"deadlineWithoutContinuousProof");
    return record;
}
// Positive control only: the operator has explicitly selected the second
// fixture app before the guarded operation. Never choose a system destination.
static NSDictionary *yellowVisibleReceiverSample(NSDictionary *target,AXUIElementRef original,
    NSDictionary *other,AXUIElementRef visible,YellowNumberReader reader,BOOL after) {
    double start=yellowNow();
    uint64_t currentEpoch=0;
    NPStageDesktop desks[512];int n=np_stage_desktops(connection,desks,512),currentCount=0;BOOL current=NO;
    for(int i=0;i<n;i++)if(!desks[i].kind&&desks[i].current) {
        currentCount++;current=desks[i].id==home.id&&!memcmp(desks[i].uuid,home.uuid,16)&&!memcmp(desks[i].display,home.display,16);
    }
    uint64_t members[8192];int count=np_stage_occupants(connection,home.id,members,8192);
    BOOL listsOriginal=NO,listsBystander=NO;
    NSDictionary *bystander=targets[1];
    for(int i=0;i<count;i++){
        if(members[i]==[target[@"number"] unsignedIntValue])listsOriginal=YES;
        if(members[i]==[bystander[@"number"] unsignedIntValue])listsBystander=YES;
    }
    NSDictionary *otherFront=yellowFront(other,visible,reader),*otherAX=yellowReceiver(other,visible,reader);
    NSDictionary *otherPhysical=observe(other,home.id,YES),*otherFixture=yellowFixture(other);
    NSDictionary *originalAX=yellowReceiver(target,original,reader),*originalFixture=yellowFixture(target);
    NSDictionary *originalPhysical=after?observe(target,[target[@"parking"] unsignedLongLongValue],NO):
        yellowAtHomeMinimized(target,original,reader);
    NSDictionary *bystanderPhysical=observe(bystander,[bystander[@"parking"] unsignedLongLongValue],NO);
    NSDictionary *closing=yellowFront(other,visible,reader);
    BOOL proven=np_engine_epoch(engine,&currentEpoch)==NP_OK&&currentEpoch==epoch&&currentCount==1&&current&&count>=0&&
        yellowKeyFront(otherFront,other,NO)&&yellowKeyFront(closing,other,NO)&&
        [otherAX[@"verified"] boolValue]&&[otherPhysical[@"verified"] boolValue]&&
        [otherFixture[@"active"] isEqual:@YES]&&[otherFixture[@"key"] isEqual:@YES]&&[otherFixture[@"main"] isEqual:@YES]&&
        [originalPhysical[@"verified"] boolValue]&&[originalAX[@"originalIdentity"] boolValue]&&
        [originalAX[@"frameMatches"] boolValue]&&[originalAX[@"minimized"] isEqual:@(!after)]&&
        [originalFixture[@"active"] isEqual:@NO]&&[originalFixture[@"key"] isEqual:@NO]&&
        [originalFixture[@"miniaturized"] isEqual:@(!after)]&&listsOriginal==!after&&
        [bystanderPhysical[@"verified"] boolValue]&&!listsBystander;
    return @{@"start":@(start),@"end":@(yellowNow()),@"complete":@(proven),@"epoch":@(currentEpoch),@"homeCurrent":@(current&&currentCount==1),
             @"front":otherFront,@"closingFront":closing,@"receiverAX":otherAX,@"receiverPhysical":otherPhysical,
             @"receiverFixture":otherFixture?:NSNull.null,@"originalAX":originalAX,@"originalPhysical":originalPhysical,
             @"originalFixture":originalFixture?:NSNull.null,@"bystander":bystanderPhysical,@"homeOccupantCount":@(count),
             @"homeListsOriginal":@(listsOriginal),@"homeListsBystander":@(listsBystander)};
}

static NSDictionary *yellowVisibleReceiverControl(NSMutableDictionary *target,AXUIElementRef original,
    NSDictionary *other,AXUIElementRef visible,YellowNumberReader reader) {
    NSMutableDictionary *result=[@{@"arm":@"preselectedOtherFixture",@"observed":@NO,@"inputUsedForRetirement":@NO,
        @"outcome":@"visibleReceiverSelectionUnconfirmed",@"receiverWindow":other[@"number"],@"hideAttempts":@0} mutableCopy];
    result[@"afterYellowBeforeSelection"]=yellowAtHomeMinimized(target,original,reader);
    double selecting=yellowNow();
    if(![result[@"afterYellowBeforeSelection"][@"verified"] boolValue]||
       !prepareFixtureFocus(other,@"yellow-visible/explicit-other-fixture-selection"))return result;
    // The two apps publish independent heartbeats on their main threads.
    pump(.075);
    NSDictionary *pre=yellowVisibleReceiverSample(target,original,other,visible,reader,NO);
    result[@"beforeTicket"]=pre;
    if(![pre[@"complete"] boolValue]||[pre[@"receiverFixture"][@"uptime"] doubleValue]<selecting||
       [pre[@"originalFixture"][@"uptime"] doubleValue]<selecting)return result;
    NPRequest hideRequest=windowRequest(target);NPReceipt receipt={0};
    hideRequest.timeout_ms=3000;
    double start=yellowNow(),deadline=start+(double)hideRequest.timeout_ms/1000;
    result[@"ticketStart"]=@(start);result[@"deadline"]=@(deadline);result[@"hideAttempts"]=@1;
    target[@"attempted"]=@YES;writeCount++;
    BOOL hidden=requestBefore(&hideRequest,NP_HIDE_MINIMIZED,@"yellow-visible/hide",&receipt,deadline);
    result[@"intent"]=[[NSUUID alloc] initWithUUIDBytes:hideRequest.intent].UUIDString;
    result[@"hideStatus"]=@(receipt.status);result[@"hideDetail"]=@(receipt.detail);
    result[@"lifetime"]=target[@"lifetime"];result[@"epoch"]=@(epoch);result[@"generation"]=generation.UUIDString;
    result[@"outcome"]=@"visibleReceiverHideUnconfirmed";
    if(!hidden||!yellowOwnedReceipt(&hideRequest,&receipt,NP_HIDDEN|NP_OWNED,0))return result;
    uint64_t park=receipt.native_id;
    target[@"parking"]=@(park);target[@"hidden"]=@YES;
    NPRequest read=windowRequest(target);double remaining=deadline-yellowNow();
    if(remaining<=.001)return result;
    read.timeout_ms=(uint32_t)(remaining*1000);
    result[@"outcome"]=@"visibleReceiverReadbackUnconfirmed";
    if(!requestBefore(&read,NP_READBACK,@"yellow-visible/readback",&receipt,deadline)||
       !yellowOwnedReceipt(&read,&receipt,NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID|NP_HIDDEN|NP_OWNED,park))return result;
    double confirmed=yellowNow();
    result[@"readbackEnd"]=@(confirmed);result[@"parking"]=@(park);
    result[@"outcome"]=@"visibleReceiverDualProofUnconfirmed";
    NSMutableArray *samples=[NSMutableArray array];result[@"samples"]=samples;
    double lastOriginal=confirmed,lastReceiver=confirmed;
    for(int i=0;i<2;i++){
        if(deadline-yellowNow()<=.10)return result;
        pump(.100);
        NSDictionary *row=yellowVisibleReceiverSample(target,original,other,visible,reader,YES);
        [samples addObject:row];
        if(![row[@"complete"] boolValue]||[row[@"end"] doubleValue]>deadline)return result;
        double originalBeat=[row[@"originalFixture"][@"uptime"] doubleValue],receiverBeat=[row[@"receiverFixture"][@"uptime"] doubleValue];
        if(originalBeat<=lastOriginal||receiverBeat<=lastReceiver)return result;
        lastOriginal=originalBeat;lastReceiver=receiverBeat;
    }
    result[@"dualPhysicalProof"]=@YES;
    // The transaction observations are sealed. No later keyboard observation
    // is included in either physical proof. sendYellowKey rechecks the exact
    // enrolled front receiver and visible home membership immediately beforehand.
    result[@"outcome"]=@"visibleReceiverRoutingUnconfirmed";
    if(deadline>yellowNow())pump(deadline-yellowNow());
    NSDictionary *beforeKey=yellowVisibleReceiverSample(target,original,other,visible,reader,YES);
    result[@"beforeIndependentKey"]=beforeKey;
    if(![beforeKey[@"complete"] boolValue]||[beforeKey[@"start"] doubleValue]<deadline)return result;
    NSDictionary *routing=sendYellowKey(other,NO,NO,visible,reader);result[@"independentRouting"]=routing;
    NSDictionary *afterKey=yellowVisibleReceiverSample(target,original,other,visible,reader,YES);
    result[@"afterIndependentKey"]=afterKey;
    BOOL routed=[routing[@"verified"] boolValue]&&[routing[@"receiverWindows"] isEqual:@[other[@"number"]]]&&
        [routing[@"appUnassignedDeliveries"] isEqual:@0]&&[afterKey[@"complete"] boolValue];
    if(routed){result[@"observed"]=@YES;result[@"outcome"]=@"preselectedVisibleReceiverRetainedWithExactKeyboard";}
    return result;
}

#include "yellow-owner-visibility.inc"
#include "yellow-home-hide.inc"
#include "yellow-raise.inc"
#include "yellow-parked-owner.inc"
#include "yellow-dock-restore.inc"
#include "yellow-application-hide.inc"
#include "yellow-never-ordered.inc"
#include "yellow-retained-responder.inc"

static NSDictionary *runYellowFocus(NSDictionary *config) {
    NSMutableDictionary *result=[@{@"observed":@NO,@"outcome":@"lastVisibleWindowSetupFailed"} mutableCopy];
    BOOL naturalVisible=[config[@"yellowHandoffExperiment"] isEqual:@"applicationHideVisible"];
    BOOL scopeOnly=[config[@"yellowHandoffExperiment"] isEqual:@"ownerSurfaceCensus"];
    BOOL applicationHide=scopeOnly||naturalVisible||[config[@"yellowHandoffExperiment"] isEqual:@"applicationHide"];
    BOOL heldPeer=[config[@"applicationHideHeldPeer"] isEqual:@YES];
    NSMutableDictionary *target=targets[applicationHide&&!heldPeer?2:0];
    BOOL positive=[config[@"yellowHandoffExperiment"] isEqual:@"visibleReceiver"];
    BOOL ownerVisibility=[config[@"yellowHandoffExperiment"] isEqual:@"ownerVisibility"];
    BOOL freshResponder=[config[@"yellowHandoffExperiment"] isEqual:@"freshVisibleResponder"];
    BOOL freshParkedOwner=[config[@"yellowHandoffExperiment"] isEqual:@"freshParkedOwner"];
    BOOL freshVisible=freshParkedOwner||freshResponder;
    BOOL parkedOwner=freshParkedOwner||[config[@"yellowHandoffExperiment"] isEqual:@"parkedOwner"];
    BOOL originalHome=[config[@"yellowHandoffExperiment"] isEqual:@"homeThenHide"];
    BOOL testResponder=(originalHome||freshResponder)&&[NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_RETAINED_RESPONDER"] isEqual:@"1"];
    if(freshResponder&&!testResponder){result[@"outcome"]=@"freshResponderEnrollmentRequired";return result;}
    BOOL homeThenHide=parkedOwner||originalHome||freshResponder;
    BOOL raise=[config[@"yellowHandoffExperiment"] isEqual:@"originalRaise"];
    BOOL dock=[config[@"yellowHandoffExperiment"] isEqual:@"originalDockRestore"];
    if(positive||ownerVisibility||homeThenHide||raise||dock||applicationHide) {
        NSDictionary *env=NSProcessInfo.processInfo.environment;
        if(![config[@"hostedKeyboardProbe"] isEqual:@YES]||![env[@"GITHUB_ACTIONS"] isEqual:@"true"]||
           ![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]||![env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"]||
           !fixtureConsoleAvailable()) {result[@"outcome"]=@"requiresDisposableHostedFixture";return result;}
    }
    YellowNumberReader reader=(YellowNumberReader)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
    id peerReceiver=nil;NSDictionary *held=nil;
    BOOL documentMode=scopeOnly&&[NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_DOCUMENT_CONTROL"] isEqual:@"1"];
    id documentResponder=nil;
    if(heldPeer){
        if(!applicationHide||naturalVisible||![config[@"externalApplicationHide"] isEqual:@YES]||!reader)return result;
        NSDictionary *peer=targets[1];AXUIElementRef parent=AXUIElementCreateApplication([peer[@"pid"] intValue]);
        if(parent){peerReceiver=CFBridgingRelease(copyFixtureAXWindow(parent,peer));CFRelease(parent);}
        if(!peerReceiver||AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)peerReceiver,.10)!=kAXErrorSuccess)return result;
        NSDictionary *before=yellowReceiver(peer,(__bridge AXUIElementRef)peerReceiver,reader);
        result[@"originalPeerBeforeParking"]=before;
        if(![before[@"verified"] isEqual:@YES]||![observe(peer,home.id,YES)[@"verified"] isEqual:@YES])return result;
    }
    NSArray *visibleIndices=(positive||naturalVisible)?@[@0,@2]:(applicationHide&&!heldPeer?@[@2]:@[@0]);
    if(!selectOnly(visibleIndices,positive?@"yellow-visible/prepare-three-windows":@"yellow-focus/last-visible")||
       (naturalVisible&&!prepareFixtureFocus(targets[0],@"application-hide/prior-visible-before-yellow"))||
       !prepareFixtureFocus(target,@"yellow-focus/pre-yellow"))return result;
    AXUIElementRef app=AXUIElementCreateApplication([target[@"pid"] intValue]);
    AXUIElementRef receiver=copyFixtureAXWindow(app,target);if(app)CFRelease(app);
    if(!receiver||!reader||AXUIElementSetMessagingTimeout(receiver,.1)!=kAXErrorSuccess) {
        if(receiver)CFRelease(receiver);
        result[@"outcome"]=@"originalReceiverUnavailable";return result;
    }
    NSDictionary *front=yellowFront(target,receiver,reader),*fixture=yellowFixture(target);
    result[@"beforeYellow"]=@{@"front":front,@"fixture":fixture?:NSNull.null};
    if(!fixture||![fixture[@"active"] boolValue]||![fixture[@"key"] boolValue]||
       ![front[@"known"] boolValue]||![front[@"sameOriginalAXObject"] boolValue]) {
        CFRelease(receiver);result[@"outcome"]=@"originalVisibleFocusUnconfirmed";return result;
    }
    if(applicationHide){
        if(heldPeer){
            NSDictionary *peer=targets[1];
            if(![peer[@"hidden"] isEqual:@YES]||![peer[@"pid"] isEqual:target[@"pid"]]||
               ![peer[@"birth"] isEqual:target[@"birth"]]||[peer[@"group"] isEqual:target[@"group"]]||
               [peer[@"member"] isEqual:target[@"member"]]||[peer[@"lifetime"] isEqual:target[@"lifetime"]]||
               ![peer[@"parking"] unsignedLongLongValue]){
                CFRelease(receiver);result[@"outcome"]=@"preexistingSiblingLeaseUnavailable";return result;}
            held=@{@"identity":[peer copy],@"receiver":peerReceiver,@"generation":generation.UUIDString,@"epoch":@(epoch),@"hid":applicationHideHIDCounters()};
            NSDictionary *proof=applicationHidePeer(held,reader,NO,@"application-hide/held-peer-before-yellow");
            result[@"heldPeerBeforeYellow"]=proof;
            if(![proof[@"verified"] isEqual:@YES]){result[@"heldPeerReturn"]=applicationHideReturnPeer(held,reader);
                CFRelease(receiver);result[@"outcome"]=@"heldPeerOriginalBindingUnavailable";return result;}
        }
        collectSurfaceDetails=naturalVisible&&[config[@"externalApplicationHide"] isEqual:@YES]&&
            [NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_OWNER_SURFACES"] isEqual:@"1"];
        if(collectSurfaceDetails)result[@"originalOwnerSurfaces"]=pairedFixtureSurfaces(reader);
        NSDictionary *source=applicationHideOwner(target,receiver,reader,held,scopeOnly);result[@"visibleOwnerInventory"]=source;
        if(![source[@"allOriginalAXWindows"] isEqual:@YES]||![source[@"allFixtureDocuments"] isEqual:@YES]||
           ![source[@"fixtureHidden"] isEqual:@NO]||![source[@"workspaceHidden"] isEqual:@NO]){
            if(held)result[@"heldPeerReturn"]=applicationHideReturnPeer(held,reader);
            CFRelease(receiver);result[@"outcome"]=held?@"originalTwoDocumentOwnerUnconfirmed":@"originalSingletonOwnerUnconfirmed";return result;
        }
    }
    if(scopeOnly||testResponder)result[@"focusAttributeBeforeYellow"]=documentFocusedAttributes(target,receiver,reader,&documentResponder,YES);
    BOOL minimized=!freshVisible&&ownerCommand(target,@"minimize")&&waitOwnerState(target,@"miniaturized",YES);
    BOOL prepared=freshVisible;
    if(minimized){
        double detected=yellowNow();
        NSDictionary *first=yellowAtHomeMinimized(target,receiver,reader);
        if([first[@"verified"] boolValue])pump(MAX(0,detected+.617-yellowNow()));
        NSDictionary *second=[first[@"verified"] boolValue]?yellowAtHomeMinimized(target,receiver,reader):nil;
        prepared=[second[@"verified"] boolValue]&&[second[@"fixture"][@"uptime"] doubleValue]>[first[@"fixture"][@"uptime"] doubleValue];
        result[@"beforeHide"]=@{@"detected":@(detected),@"first":first,@"second":second?:NSNull.null,@"verified":@(prepared)};
    }
    if(prepared&&positive){
        NSDictionary *other=targets[2];AXUIElementRef app=AXUIElementCreateApplication([other[@"pid"] intValue]);
        AXUIElementRef visible=app?copyFixtureAXWindow(app,other):NULL;if(app)CFRelease(app);
        if(visible&&AXUIElementSetMessagingTimeout(visible,.10)==kAXErrorSuccess){
            NSDictionary *control=yellowVisibleReceiverControl(target,receiver,other,visible,reader);
            result[@"visibleReceiverControl"]=control;result[@"observed"]=control[@"observed"];result[@"outcome"]=control[@"outcome"];
        } else result[@"outcome"]=@"visibleReceiverAXIdentityUnavailable";
        if(visible)CFRelease(visible);
    } else if(prepared&&scopeOnly){
        {
            NSDictionary *a=documentFocusedAttributes(target,receiver,reader,&documentResponder,NO);pump(.10);
            result[@"focusAttributeWhileMinimized"]=@[a,documentFocusedAttributes(target,receiver,reader,&documentResponder,NO)];
        }
        NSArray *inventory=allSpaces();double start=yellowNow();
        NSArray *rows=inventory?applicationHidePair(target,receiver,reader,inventory,nil,NO,YES):@[];
        BOOL complete=applicationHidePhase(rows,start,start+3,NO)&&yellowNow()<=start+3;
        NSDictionary *prior=nil;
        for(NSDictionary *row in rows){
            NSDictionary *owner=row[@"owner"],*surface=owner[@"externalOwnerSurfaces"];
            complete=complete&&[row[@"originalMinimizedAtHome"] isEqual:@YES]&&
                ([surface[@"status"] isEqual:@0]||[surface[@"status"] isEqual:@1])&&[owner[@"axWindowsRead"] isEqual:@0];
            NSDictionary *scope=@{@"surfaceStatus":surface[@"status"],@"ownerSurfaces":surface[@"ownerSurfaceCount"],
                @"cgListsOriginal":surface[@"originalPresent"],@"axWindowCount":owner[@"ownerAXCount"],
                @"axOnlyOriginal":owner[@"singletonAXWindow"]};
            if(prior&&![scope isEqual:prior])complete=NO;
            prior=scope;
        }
        result[@"ownerSurfaceCensus"]=@{@"samples":rows,@"stableScope":complete?prior:NSNull.null,
            @"applicationHideAttempts":@0,@"applicationUnhideAttempts":@0,@"retirementAttempts":@0,@"keyEvents":@0,@"productionAdmission":@NO};
        result[@"observed"]=@(complete);result[@"outcome"]=complete?@"externalOwnerScopeMeasured":@"externalOwnerScopeUnknown";
        if(documentMode)result[@"neverOrderedWindowControl"]=neverOrderedWindowControl(target,receiver,reader);

    } else if(prepared&&applicationHide){
        // A real rejected mutating request puts the handle into recovery-only
        // mode. Keep this independent trial healthy by doing only the original
        // focus admission reads before the sole post-handoff operation.
        NSDictionary *trial=yellowApplicationHide(target,receiver,reader,naturalVisible,[config[@"externalApplicationHide"] isEqual:@YES],held);result[@"applicationHide"]=trial;
        result[@"outcome"]=trial[@"outcome"];result[@"observed"]=trial[@"observed"];
    } else if(prepared&&(raise||dock)){
        NSDictionary *ticket=yellowObserveRetirement(target,receiver,reader);result[@"originalTicket"]=ticket;
        NSDictionary *trial=dock?yellowDockRestore(target,receiver,reader,ticket):yellowRaiseOriginal(target,receiver,reader,ticket);
        result[dock?@"originalDockRestore":@"originalRaise"]=trial;
        result[@"outcome"]=trial[@"outcome"];result[@"observed"]=trial[@"observed"];
    } else if(prepared&&homeThenHide){
        NSMutableDictionary *test=[yellowHomeThenHide(target,receiver,reader,freshVisible) mutableCopy];
        NSMutableDictionary *ownerTrial=nil;
        if(testResponder){
            ownerTrial=[yellowClearRetainedResponder(target,receiver,reader,documentResponder,test) mutableCopy];
            result[@"retainedResponder"]=ownerTrial;
        } else if(freshVisible&&[test[@"observed"] boolValue]&&[test[@"outcome"] isEqual:@"sameFrontOwnerNoKeyAfterOrdinaryHide"]){
            result[@"parkedOwner"]=@{@"ownerWrites":@0,@"reason":@"freshOrdinaryHideAlreadyReleasedOriginalKey"};
        } else if(parkedOwner){
            ownerTrial=[yellowParkedOwner(target,receiver,reader,test) mutableCopy];
            result[@"parkedOwner"]=ownerTrial;
            if([ownerTrial[@"ownerWrites"] isEqual:@1]){
                // Reorder only the owner's retained original object, including
                // after a command timeout. Engine RESTORE still owns the return.
                BOOL reordered=yellowVisibilityCommand(target,@"probeReorderParkedOriginal",yellowNow()+3);
                ownerTrial[@"reorderAcknowledged"]=@(reordered);
                if(!reordered){ownerTrial[@"observed"]=@NO;ownerTrial[@"outcome"]=@"parkedOwnerReorderUnconfirmed";}
            }
        }
        if([target[@"hidden"] boolValue]){
            BOOL returned=show(target,@"yellow-home-hide/return-original");
            if(ownerTrial){
                ownerTrial[@"originalReturnConfirmed"]=@(returned);
                if(returned&&testResponder&&[ownerTrial[@"outcome"] isEqual:@"originalAppReceivedWithoutWindowAfterResponderWrite"]){
                    NSDictionary *positive=nil;
                    if(frontmostApplication().processIdentifier==[target[@"pid"] intValue]&&ownerMatches(target)&&
                       prepareFixtureFocus(target,@"responder/returned-original-positive"))
                        positive=sendYellowKey(target,NO,NO,receiver,reader);
                    ownerTrial[@"returnedWindowPositive"]=positive?:NSNull.null;
                    if(![positive[@"verified"] isEqual:@YES]||![positive[@"receiverWindows"] isEqual:@[target[@"number"]]]){
                        ownerTrial[@"observed"]=@NO;ownerTrial[@"outcome"]=@"returnedResponderPositiveUnavailable";}
                }
                if(!returned){ownerTrial[@"observed"]=@NO;ownerTrial[@"outcome"]=@"originalWindowReturnUnconfirmed";}
            }
            test[@"originalReturnConfirmed"]=@(returned);
            if(!returned){test[@"observed"]=@NO;test[@"outcome"]=@"originalWindowReturnUnconfirmed";}
            else if(!parkedOwner&&[test[@"outcome"] isEqual:@"unassignedRoutingAwaitingVisibleControl"]){
                // Only the original app/window after its verified return can
                // provide this independent positive control. Never select a bystander.
                if(frontmostApplication().processIdentifier==[target[@"pid"] intValue]&&ownerMatches(target)&&
                   prepareFixtureFocus(target,@"yellow-home-hide/returned-window-control")){
                    NSDictionary *positive=sendYellowKey(target,NO,NO,receiver,reader);test[@"visiblePositiveControl"]=positive;
                    NSArray *prior=test[@"independentRouting"][@"after"],*now=positive[@"before"];
                    BOOL continuous=prior.count==targets.count&&now.count==targets.count;
                    for(NSUInteger i=0;i<MIN(prior.count,now.count);i++)
                        for(NSString *k in @[@"pid",@"birth",@"number",@"appCount",@"unassignedCount",@"windowCount"])
                            continuous=continuous&&[prior[i][k] isEqual:now[i][k]];
                    if(continuous&&[positive[@"verified"] boolValue]&&[positive[@"receiverWindows"] isEqual:@[target[@"number"]]]){
                        test[@"observed"]=@YES;test[@"outcome"]=@"originalOwnerReceivedKeyWithoutDocumentAfterOrdinaryHide";
                    }
                }
            }
        }
        result[@"homeThenHide"]=test;NSDictionary *final=ownerTrial?:test;result[@"observed"]=final[@"observed"];result[@"outcome"]=final[@"outcome"];
    } else if(prepared&&ownerVisibility){
        NSDictionary *ticket=yellowObserveRetirement(target,receiver,reader);
        result[@"originalTicket"]=ticket;
        NSMutableDictionary *test=[yellowOwnerVisibility(target,receiver,reader,ticket) mutableCopy];
        if([test[@"orderRequested"] boolValue]){
            // An acknowledged write and a timed-out write both need return.
            // Revalidate the original owner; restore only this addressable fixture.
            BOOL returned=yellowVisibilityCommand(target,@"probeReturnOriginal",yellowNow()+3)&&
                verify(target,home.id,YES,@"yellow-owner-visibility/original-return");
            test[@"originalOwnerReturnConfirmed"]=@(returned);
            if(!returned){test[@"observed"]=@NO;test[@"outcome"]=@"originalOwnerReturnUnconfirmed";}
        }
        result[@"ownerVisibility"]=test;result[@"observed"]=test[@"observed"];result[@"outcome"]=test[@"outcome"];
    } else if(prepared){
        NSDictionary *record=yellowObserveRetirement(target,receiver,reader);
        result[@"originalTicket"]=record;result[@"outcome"]=record[@"outcome"];
        result[@"observed"]=@([record[@"naturalConvergence"] boolValue] || [record[@"guardedReturn"][@"verified"] boolValue]);
        if([record[@"retainedAtObservedEndpoint"] boolValue]){
            double remaining=[record[@"deadline"] doubleValue]-yellowNow();
            if(remaining>0)pump(remaining);
            double experimentStart=yellowNow();
            result[@"independentExperimentStart"]=@(experimentStart);
            result[@"inputObservationsUsedForRetirement"]=@NO;
            NSDictionary *env=NSProcessInfo.processInfo.environment;
            BOOL allowed=experimentStart>=[record[@"deadline"] doubleValue]&&[config[@"hostedKeyboardProbe"] isEqual:@YES]&&[env[@"GITHUB_ACTIONS"] isEqual:@"true"]&&
                [env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]&&
                [env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"];
            if(allowed){
                NSDictionary *hidden=sendYellowKey(target,YES,NO,receiver,reader);result[@"hiddenRoutingExperiment"]=hidden;
                result[@"outcome"]=@"keyboardRoutingUnknown";
                if([config[@"yellowHandoffExperiment"] isEqual:@"appFrontmost"]){
                    // The original ticket and its read-only samples have closed.
                    // A positive window dispatch suffices to establish this
                    // experiment's starting state; no post-handoff key is sent.
                    BOOL hit=[hidden[@"verified"] boolValue]&&[hidden[@"receiverWindows"] isEqual:@[target[@"number"]]];
                    result[@"observed"]=@NO;
                    result[@"outcome"]=@"hiddenDeliveryNotConfirmedForFrontmostExperiment";
                    if(hit){
                        NSDictionary *post=yellowRelinquish(target,NO,receiver,reader);result[@"postClearFrontmost"]=post;
                        if(show(target,@"yellow-focus/return-before-fresh-minimize")&&
                           prepareFixtureFocus(target,@"yellow-focus/fresh-original-visible")&&
                           ownerCommand(target,@"minimize")&&waitOwnerState(target,@"miniaturized",YES)){
                            // Fresh yellow after the previous target returned.
                            // This phase issues no HIDE, no clear-min, no key.
                            NSDictionary *pre=yellowRelinquish(target,YES,receiver,reader);result[@"preClearFrontmost"]=pre;
                            result[@"observed"]=@([post[@"observed"] boolValue]&&[pre[@"observed"] boolValue]);
                            result[@"outcome"]=[result[@"observed"] boolValue]?@"pairedFrontmostSetterObserved":@"pairedFrontmostSetterIncomplete";
                        } else result[@"outcome"]=@"freshVisibleMinimizeSetupFailed";
                    }
                } else {
                    NSDictionary *lastRouting=hidden;
                    if([hidden[@"verified"] boolValue]&&[hidden[@"receiverWindows"] isEqual:@[target[@"number"]]]) {
                        NSDictionary *main=yellowResignMain(target,receiver,reader);
                        result[@"hiddenAXMainExperiment"]=main;
                        if([main[@"afterWriteRouting"][@"sent"] boolValue])lastRouting=main[@"afterWriteRouting"];
                    }
                    BOOL returned=show(target,@"yellow-focus/post-experiment-return");
                    if(returned&&[hidden[@"sent"] boolValue]&&prepareFixtureFocus(target,@"yellow-focus/positive-control")){
                        NSDictionary *positive=sendYellowKey(target,NO,NO,receiver,reader);result[@"visiblePositiveControl"]=positive;
                        NSArray *original=@[target[@"number"]],*received=hidden[@"receiverWindows"];
                        BOOL countsContinuous=YES;NSArray *afterHidden=lastRouting[@"after"],*beforeControl=positive[@"before"];
                        for(NSUInteger i=0;i<targets.count;i++){
                            if(i>=afterHidden.count||i>=beforeControl.count){countsContinuous=NO;break;}
                            for(NSString *k in @[@"pid",@"birth",@"number",@"appCount",@"unassignedCount",@"windowCount"])
                                countsContinuous=countsContinuous&&[afterHidden[i][k] isEqual:beforeControl[i][k]];
                        }
                        result[@"betweenExperimentCountsUnchanged"]=@(countsContinuous);
                        BOOL control=countsContinuous&&[positive[@"verified"] boolValue]&&[positive[@"receiverWindows"] isEqual:original];
                        if(control&&[hidden[@"verified"] boolValue]){
                            if([received isEqual:original])result[@"outcome"]=@"hiddenOriginalReceivedKeyboard";
                            else if(received.count==1)result[@"outcome"]=@"keyboardReceivedByOtherFixtureWindow";
                            else if([hidden[@"appUnassignedDeliveries"] integerValue]==1)result[@"outcome"]=@"fixtureApplicationReceivedWithoutDocumentWindow";
                            result[@"observed"]=@(![result[@"outcome"] isEqual:@"keyboardRoutingUnknown"]);
                        }
                    }
                }
            } else result[@"outcome"]=@"keyboardExperimentRequiresDisposableHostedRunner";
        }
    } else result[@"outcome"]=minimized?@"originalMinimizedHomeUnconfirmed":@"nativeYellowNotConfirmed";
    if([target[@"hidden"] boolValue]&&!show(target,@"yellow-focus/return-original")){
        result[@"observed"]=@NO;result[@"outcome"]=@"targetReturnUnconfirmed";
    }
    // If yellow succeeded but the engine could not adopt the original, ask
    // only its proven owner to undo that native minimize. RELEASE_SPACES and
    // the independent all-window/two-sample inventory check still run outside.
    if(ownerMatches(target)&&ownerState(target,@"miniaturized",YES)) {
        if(!ownerCommand(target,@"restore")||!waitOwnerState(target,@"miniaturized",NO)){
            result[@"observed"]=@NO;result[@"outcome"]=@"nativeYellowReturnUnconfirmed";
        }
    }
    if(applicationHide){
        pump(.10);
        NSDictionary *first=yellowReceiver(target,receiver,reader);pump(.10);
        NSDictionary *second=yellowReceiver(target,receiver,reader);
        if(held){
            NSDictionary *returned=applicationHideReturnPeer(held,reader);result[@"heldPeerReturn"]=returned;
            BOOL confirmed=[returned[@"confirmed"] isEqual:@YES];
            if(!confirmed){result[@"observed"]=@NO;result[@"outcome"]=@"originalHeldPeerReturnUnconfirmed";}
        }
        NSDictionary *owner=applicationHideOwner(target,receiver,reader,held,scopeOnly);
        BOOL returned=[first[@"verified"] isEqual:@YES]&&[second[@"verified"] isEqual:@YES]&&
            [owner[@"allOriginalAXWindows"] isEqual:@YES]&&[owner[@"allFixtureDocuments"] isEqual:@YES]&&
            [owner[@"workspaceHidden"] isEqual:@NO]&&[owner[@"fixtureHidden"] isEqual:@NO]&&verify(target,home.id,YES,@"application-hide/original-return");
        result[@"applicationHideReturn"]=@{@"first":first,@"second":second,@"owner":owner,@"confirmed":@(returned)};
        if(!returned){result[@"observed"]=@NO;result[@"outcome"]=@"originalWindowReturnUnconfirmed";}
        if(collectSurfaceDetails)result[@"returnedOwnerSurfaces"]=pairedFixtureSurfaces(reader);
        if(scopeOnly)result[@"focusAttributeAfterReturn"]=documentFocusedAttributes(target,receiver,reader,&documentResponder,NO);
    }
    CFRelease(receiver);return result;
}
