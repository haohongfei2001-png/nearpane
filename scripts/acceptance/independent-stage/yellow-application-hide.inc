// Process-wide diagnostic for the single-document disposable fixture B. Never
// send events to an app selected by macOS, or activate one to permit a write.
static NSDictionary *applicationHideOwner(NSDictionary *t,AXUIElementRef original,YellowNumberReader reader) {
    pid_t pid=[t[@"pid"] intValue];NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    BOOL bound=ownerMatches(t)&&[app.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-b"];
    NSDictionary *s=readJSON([t[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    double age=yellowNow()-[s[@"uptime"] doubleValue];
    NSArray *docs=s[@"windows"];BOOL fixture=bound&&age>=0&&age<=.3&&[s[@"nonce"] isEqual:runNonce]&&
        [s[@"pid"] isEqual:t[@"pid"]]&&[s[@"birth"] isEqual:t[@"birth"]]&&[s[@"bundle"] isEqual:app.bundleIdentifier]&&
        docs.count==1&&[docs[0][@"number"] isEqual:t[@"number"]]&&[s[@"otherInteractiveWindowCount"] isEqual:@0];
    AXUIElementRef owner=bound?AXUIElementCreateApplication(pid):NULL;CFTypeRef raw=NULL;
    AXError rc=owner?AXUIElementSetMessagingTimeout(owner,.10):kAXErrorFailure;
    if(rc==kAXErrorSuccess)rc=AXUIElementCopyAttributeValue(owner,kAXWindowsAttribute,&raw);
    NSArray *windows=rc==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFArrayGetTypeID()?(__bridge NSArray *)raw:nil;
    BOOL one=NO;
    if(windows.count==1){
        AXUIElementRef w=(__bridge AXUIElementRef)windows[0];CGWindowID number=0;pid_t actual=0;
        one=CFGetTypeID(w)==AXUIElementGetTypeID()&&CFEqual(w,original)&&AXUIElementGetPid(w,&actual)==kAXErrorSuccess&&
            actual==pid&&reader(w,&number)==kAXErrorSuccess&&number==[t[@"number"] unsignedIntValue];
    }
    NSDictionary *result=@{@"axWindowsRead":@(rc),@"ownerAXCount":windows?@(windows.count):NSNull.null,
        @"singletonAXWindow":@(one),@"singletonFixture":@(fixture),@"appKitDocumentCount":@(docs.count),
        @"otherInteractiveWindows":s[@"otherInteractiveWindowCount"]?:NSNull.null,@"fixtureUptime":s[@"uptime"]?:NSNull.null,
        @"fixtureHidden":fixture?s[@"applicationHidden"]?:NSNull.null:NSNull.null,@"workspaceHidden":bound?@(app.hidden):NSNull.null,
        @"fixtureActive":fixture?s[@"applicationActive"]:NSNull.null};
    if(raw)CFRelease(raw);if(owner)CFRelease(owner);return result;
}
static NSArray *applicationHidePair(NSDictionary *t,AXUIElementRef w,YellowNumberReader reader,NSArray *inventory) {
    NSMutableArray *samples=[NSMutableArray array];
    for(int i=0;i<2;i++){
        pump(.10);
        NSDictionary *s=yellowVisibilitySample(t,w,reader),*o=applicationHideOwner(t,w,reader);
        BOOL bystanders=[s[@"bystanders"] count]==2;
        for(NSDictionary *other in s[@"bystanders"])bystanders=bystanders&&[other[@"verified"] isEqual:@YES];
        BOOL mini=[s[@"originalAX"][@"originalIdentity"] isEqual:@YES]&&[s[@"originalAX"][@"frameMatches"] isEqual:@YES]&&
            [s[@"originalAX"][@"minimized"] isEqual:@YES]&&[s[@"fixture"][@"miniaturized"] isEqual:@YES]&&
            [s[@"space"] isEqual:@(home.id)]&&[s[@"homeMatches"] isEqual:@1]&&[s[@"originalDesktopCurrent"] isEqual:@YES]&&
            ([s[@"cgRead"] isEqual:@0]||([s[@"cgRead"] isEqual:@1]&&[s[@"cgOnScreen"] isEqual:@NO]))&&
            [s[@"epoch"] isEqual:@(epoch)]&&bystanders&&[inventory isEqual:allSpaces()]&&[o[@"singletonFixture"] isEqual:@YES]&&
            ([o[@"singletonAXWindow"] isEqual:@YES]||[o[@"ownerAXCount"] isEqual:@0]);
        [samples addObject:@{@"physical":s,@"owner":o,@"originalMinimizedAtHome":@(mini)}];
    }
    return samples;
}
static BOOL applicationHidePhase(NSArray *pair,double from,double until,BOOL hidden) {
    double prior=from;
    for(NSDictionary *row in pair){
        NSDictionary *o=row[@"owner"],*s=row[@"physical"];
        if(![o[@"singletonFixture"] isEqual:@YES]||![o[@"fixtureHidden"] isEqual:@(hidden)]||
           ![o[@"workspaceHidden"] isEqual:@(hidden)]||[o[@"fixtureUptime"] doubleValue]<=prior||
           [s[@"start"] doubleValue]<from||[s[@"end"] doubleValue]>until)return NO;
        prior=[o[@"fixtureUptime"] doubleValue];
    }
    return pair.count==2;
}
static NSDictionary *yellowApplicationHide(NSMutableDictionary *t,AXUIElementRef w,YellowNumberReader reader,NSDictionary *ticket) {
    NSMutableDictionary *r=[@{@"observed":@NO,@"outcome":@"guardedTicketUnconfirmed",@"hideAttempts":@0,@"unhideAttempts":@0,
        @"independentOp14Attempts":@0,@"keyEvents":@0,@"keyboardIsolation":@"UNKNOWN",@"explicitExternalActivation":@NO,
        @"usedForRetirement":@NO,@"qualificationGranted":@NO} mutableCopy];
    if(![ticket[@"guardedReturn"][@"verified"] isEqual:@YES]||![ticket[@"outcome"] isEqual:@"nativeMinimizationPreservedWithoutHandoff"])return r;
    double expiry=[ticket[@"deadline"] doubleValue];if(yellowNow()<expiry)pump(expiry-yellowNow());
    NSArray *inventory=allSpaces();if(!inventory)return r;
    double start=yellowNow(),deadline=start+3;NSArray *before=applicationHidePair(t,w,reader,inventory);r[@"before"]=before;
    r[@"originalDeadline"]=@(expiry);r[@"start"]=@(start);r[@"outcome"]=@"originalApplicationScopeUnconfirmed";
    if(!applicationHidePhase(before,start,deadline,NO)||!fixtureConsoleAvailable())return r;
    for(NSDictionary *row in before)if(![row[@"originalMinimizedAtHome"] isEqual:@YES]||![row[@"physical"][@"noFocus"] isEqual:@YES]||
        ![row[@"physical"][@"exactDockTileCount"] isEqual:@1])return r;
    NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:[t[@"pid"] intValue]];
    if(!ownerMatches(t)||![app.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-b"]||app.hidden||app.terminated||
       frontmostApplication().processIdentifier!=app.processIdentifier||yellowNow()>=deadline)return r;
    r[@"hideAttempts"]=@1;r[@"hideRequestSent"]=@([app hide]);double sent=yellowNow();
    NSArray *hidden=applicationHidePair(t,w,reader,inventory);r[@"afterHide"]=hidden;
    BOOL hiddenConfirmed=applicationHidePhase(hidden,sent,deadline,YES);r[@"appHideConfirmed"]=@(hiddenConfirmed);
    // Undo the very same app-wide request even if its acknowledgment or AX
    // observations were incomplete. This original owner's API cannot activate it.
    r[@"outcome"]=@"originalApplicationUnhideUnconfirmed";
    if(!ownerMatches(t)||!fixtureConsoleAvailable())return r;
    r[@"unhideAttempts"]=@1;BOOL acknowledged=yellowVisibilityCommand(t,@"probeUnhideWithoutActivation",yellowNow()+3);
    r[@"unhideAcknowledged"]=@(acknowledged);double unhidden=yellowNow();
    NSArray *after=applicationHidePair(t,w,reader,inventory);r[@"afterUnhideWithoutActivation"]=after;
    if(!acknowledged||!applicationHidePhase(after,unhidden,unhidden+3,NO))return r;
    if(!hiddenConfirmed||![r[@"hideRequestSent"] isEqual:@YES]){r[@"outcome"]=@"originalAppHideUnconfirmed";return r;}
    NSDictionary *first=after[0][@"physical"],*last=after[1][@"physical"];
    for(NSDictionary *row in after)if(![row[@"originalMinimizedAtHome"] isEqual:@YES]){
        r[@"outcome"]=@"originalMinimizedReceiverOrGeometryUnavailableAfterUnhide";return r;}
    NSDictionary *front=last[@"closingFront"];BOOL stable=YES;
    for(NSDictionary *s in @[first,last])for(NSDictionary *f in @[s[@"openingFront"],s[@"closingFront"]])
        stable=stable&&[f[@"workspacePID"] isEqual:front[@"workspacePID"]]&&[f[@"workspaceBirth"] isEqual:front[@"workspaceBirth"]]&&
            [f[@"workspaceBirth"] unsignedLongLongValue]>0&&[f[@"openingProcess"][@"birth"] isEqual:f[@"closingProcess"][@"birth"]];
    r[@"stableNaturalFront"]=@(stable);r[@"naturalFrontChanged"]=@(![front[@"workspacePID"] isEqual:t[@"pid"]]);
    if(!stable){r[@"outcome"]=@"naturalFrontUnstable";return r;}
    uint32_t n=[t[@"number"] unsignedIntValue];pid_t pid=[t[@"pid"] intValue];uint64_t birthTime=[t[@"birth"] unsignedLongLongValue];
    id focus=CFBridgingRelease(np_stage_minimized_focus(n,pid,birthTime));
    BOOL authorized=focus&&np_stage_confirm_minimized_focus((__bridge void *)focus,n,pid,birthTime);
    r[@"nativeFocusGuard"]=@(authorized);
    if(!authorized){r[@"outcome"]=@"originalRemainsMinimizedWithoutNativeFocusAuthority";r[@"observed"]=@YES;return r;}
    if(!ownerMatches(t)||!fixtureConsoleAvailable()||![inventory isEqual:allSpaces()])return r;
    r[@"independentOp14Attempts"]=@1;NPRequest request=windowRequest(t);NPReceipt receipt={0};
    request.timeout_ms=3000;double began=yellowNow(),end=began+3;t[@"attempted"]=@YES;writeCount++;
    BOOL accepted=requestBefore(&request,NP_HIDE_MINIMIZED,@"application-hide/independent-op14",&receipt,end)&&
        yellowOwnedReceipt(&request,&receipt,NP_HIDDEN|NP_OWNED,0);
    r[@"op14Status"]=@(receipt.status);r[@"op14Detail"]=@(receipt.detail);r[@"op14Begin"]=@(began);r[@"op14Deadline"]=@(end);
    if(!accepted){r[@"outcome"]=@"independentGuardedOp14Unconfirmed";return r;}
    uint64_t park=receipt.native_id;t[@"parking"]=@(park);t[@"hidden"]=@YES;r[@"parking"]=@(park);
    NPRequest read=windowRequest(t);double remaining=end-yellowNow();
    r[@"outcome"]=@"independentOriginalReadbackUnconfirmed";if(remaining<=.001)return r;
    read.timeout_ms=(uint32_t)(remaining*1000);
    if(!requestBefore(&read,NP_READBACK,@"application-hide/readback",&receipt,end)||
       !yellowOwnedReceipt(&read,&receipt,NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID|NP_HIDDEN|NP_OWNED,park))return r;
    NSMutableArray *rows=[NSMutableArray array];r[@"hiddenReadbacks"]=rows;double beat=yellowNow();
    for(int i=0;i<2;i++){
        pump(.10);NSDictionary *row=parkedOwnerSample(t,w,reader);[rows addObject:row];NSDictionary *s=row[@"sample"],*f=s[@"front"];
        if(![s[@"physicalComplete"] isEqual:@YES]||![f[@"workspacePID"] isEqual:front[@"workspacePID"]]||
           ![f[@"workspaceBirth"] isEqual:front[@"workspaceBirth"]]||[f[@"sameOriginalAXObject"] isEqual:@YES]||
           ![row[@"windowSpace"] isEqual:@(park)]||![row[@"parkedMatches"] isEqual:@1]||![row[@"cgOnScreen"] isEqual:@NO]||
           ![row[@"cgOriginalAndFrame"] isEqual:@YES]||![row[@"dockTile"] isEqual:@0]||
           ![s[@"fixture"][@"miniaturized"] isEqual:@NO]||![s[@"fixture"][@"key"] isEqual:@NO]||
           ![s[@"fixture"][@"main"] isEqual:@NO]||[s[@"fixture"][@"uptime"] doubleValue]<=beat||
           [row[@"end"] doubleValue]>end)return r;
        if(!np_stage_confirm_minimized_focus((__bridge void *)focus,n,pid,birthTime))return r;
        beat=[s[@"fixture"][@"uptime"] doubleValue];
    }
    r[@"outcome"]=@"originalParkedAfterNaturalApplicationHandoff";r[@"observed"]=@YES;return r;
}
