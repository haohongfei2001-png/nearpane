// One engineering attempt on the ordinary AX window. All mutations and the
// subsequent readback share a budget measured before clearing minimization.
static BOOL homeHideContext(NSDictionary *target,NSDictionary *front,NSArray *inventory) {
    return [front[@"workspacePID"] isEqual:target[@"pid"]]&&[front[@"workspaceBirth"] isEqual:target[@"birth"]]&&
        [inventory isEqual:allSpaces()];
}
// Capture intermediate CG observations while the existing native ticket is
// pending. A CG onscreen row identifies a possible visible flash; it has no
// display-presented timestamp. Record only the fixture and the actual front PID.
static NSDictionary *homeHideProgress(NSDictionary *target) {
    double start=yellowNow();pid_t front=frontmostApplication().processIdentifier;
    uint64_t started=birth(front);NPStageDesktop desks[512];int n=np_stage_desktops(connection,desks,512),current=0;BOOL matching=NO;
    for(int i=0;i<n;i++)if(!desks[i].kind&&desks[i].current){
        current++;matching=desks[i].id==home.id&&!memcmp(home.uuid,desks[i].uuid,16)&&!memcmp(home.display,desks[i].display,16);
    }
    NPStageWindow cg={0};int read=np_stage_window([target[@"number"] unsignedIntValue],&cg);
    BOOL unchanged=front==[target[@"pid"] intValue]&&started==[target[@"birth"] unsignedLongLongValue]&&current==1&&matching;
    return @{@"start":@(start),@"end":@(yellowNow()),@"foregroundPID":@(front),@"foregroundBirth":@(started),
        @"desktopRead":@(n),@"currentOrdinaryCount":@(current),@"originalHomeCurrent":@(matching),
        @"cgRead":@(read),@"originalOnScreen":read==1&&cg.pid==[target[@"pid"] intValue]&&
            cg.birth==[target[@"birth"] unsignedLongLongValue]?@(cg.onboard):NSNull.null,@"contextUnchanged":@(unchanged)};
}
static int homeHideHiddenFocus(NSDictionary *sample,NSDictionary *target) {
    if(![sample[@"complete"] boolValue])return 0;
    NSDictionary *fixture=sample[@"fixture"],*front=sample[@"front"];
    if(![fixture[@"active"] isEqual:@YES]||![fixture[@"miniaturized"] isEqual:@NO])return 0;
    if(yellowKeyFront(front,target,NO))return 2;
    if(yellowKeyFront(front,target,YES)&&[fixture[@"main"] isEqual:@NO]&&[fixture[@"key"] isEqual:@NO])return 1;
    return 0;
}
static double yellowRestoreOriginalAtHome(NSMutableDictionary *r,NSDictionary *target,AXUIElementRef receiver,
                                          YellowNumberReader reader,NSArray *inventory) {
    Boolean settable=false;AXError canSet=AXUIElementIsAttributeSettable(receiver,kAXMinimizedAttribute,&settable);
    r[@"settableRead"]=@(canSet);r[@"settable"]=@(settable);
    NSArray *pre=yellowVisibilityPair(target,receiver,reader,yellowNow()+1.5);r[@"minimizedOnHome"]=pre;
    if(pre.count!=2||canSet!=kAXErrorSuccess||!settable||!yellowVisibilityKnown(pre,0,INFINITY,@"known")||
       !yellowVisibilityBoth(pre,YES,YES)||!ownerMatches(target)||![inventory isEqual:allSpaces()])return 0;
    for(NSDictionary *s in pre)if(!([s[@"cgOnScreen"] isEqual:@NO]||[s[@"cgRead"] isEqual:@0]))return 0;
    double start=yellowNow(),deadline=start+3;
    r[@"start"]=@(start);r[@"deadline"]=@(deadline);r[@"clearAttempts"]=@1;
    AXError code=AXUIElementSetAttributeValue(receiver,kAXMinimizedAttribute,kCFBooleanFalse);
    r[@"clearCode"]=@(code);double cleared=yellowNow();r[@"clearEnded"]=@(cleared);
    r[@"outcome"]=@"ordinaryHomeClearUnconfirmed";
    if(code!=kAXErrorSuccess||cleared>=deadline)return 0;

    // Read during native deminiaturization. Only the exact original can
    // authorize the ordinary HIDE. A foreground/Space change stops the arm.
    NSMutableArray *visible=[NSMutableArray array];r[@"duringHomeRestore"]=visible;
    BOOL key=NO;
    while(yellowNow()<deadline){
        NSDictionary *s=yellowVisibilitySample(target,receiver,reader);[visible addObject:s];
        if([s[@"cgOnScreen"] isEqual:@YES]){
            r[@"onscreenReappearance"]=@YES;
            if(!r[@"firstReappearanceRead"])r[@"firstReappearanceRead"]=s[@"end"];
        }
        NSDictionary *opening=s[@"openingFront"], *closing=s[@"closingFront"];
        NSArray *nowSpaces=allSpaces();
        BOOL ownerCurrent=[opening[@"workspacePID"] isEqual:target[@"pid"]]&&
            [closing[@"workspacePID"] isEqual:target[@"pid"]]&&
            [opening[@"workspaceBirth"] isEqual:target[@"birth"]]&&
            [closing[@"workspaceBirth"] isEqual:target[@"birth"]]&&ownerMatches(target);
        if(!ownerCurrent||![s[@"originalDesktopCurrent"] boolValue]||![inventory isEqual:nowSpaces]){
            r[@"contextAtStop"]=@{@"ownerStillOriginal":@(ownerCurrent),@"expectedIDs":inventory,
                @"observedIDs":nowSpaces?:NSNull.null,@"currentHome":s[@"originalDesktopCurrent"],
                @"openingFront":opening,@"closingFront":closing};
            r[@"outcome"]=!ownerCurrent?@"foregroundOwnerChangedDuringHomeRestore":
                ![s[@"originalDesktopCurrent"] boolValue]?@"currentDesktopChangedDuringHomeRestore":
                nowSpaces?@"spaceInventoryChangedDuringHomeRestore":@"spaceInventoryUnreadableDuringHomeRestore";
            // The first divergence permanently ends this write sequence. Observe
            // the same original and inventory once more to classify the transition.
            if(ownerCurrent&&yellowNow()+.16<deadline){
                pump(.16);
                r[@"passiveAfterStop"]=yellowVisibilitySample(target,receiver,reader);
                r[@"passiveInventoryAfterStop"]=allSpaces()?:NSNull.null;
            }
            return 0;
        }
        if([s[@"end"] doubleValue]>deadline)break;
        key=[s[@"known"] boolValue]&&[s[@"originalAX"][@"minimized"] isEqual:@NO]&&
            [s[@"originalFocus"] boolValue]&&[s[@"cgOnScreen"] isEqual:@YES]&&[s[@"fixture"][@"uptime"] doubleValue]>=cleared;
        if(key)break;
        pump(MIN(.035,MAX(0,deadline-yellowNow())));
    }
    r[@"visibleKeyObserved"]=@(key);r[@"outcome"]=@"originalVisibleKeyUnconfirmed";
    if(!key||!ownerMatches(target)||!fixtureConsoleAvailable()||yellowNow()>=deadline-.001)return 0;
    r[@"productOutcome"]=@"visibleOriginalReappearedDuringYellowRetirement";
    return deadline;
}
static double yellowFreshKeyAtHome(NSMutableDictionary *r,NSDictionary *target,AXUIElementRef receiver,
                                  YellowNumberReader reader,NSArray *inventory) {
    double start=yellowNow(),deadline=start+3;
    r[@"start"]=@(start);r[@"deadline"]=@(deadline);r[@"nativeYellowAttempts"]=@0;
    r[@"outcome"]=@"freshVisibleKeyAtHomeUnconfirmed";
    pump(.08);
    NSArray *pre=yellowVisibilityPair(target,receiver,reader,deadline);r[@"beforeFreshOrdinaryHide"]=pre;
    if(!yellowVisibilityKnown(pre,start,deadline,@"known")||!yellowVisibilityBoth(pre,NO,NO)||
       ![inventory isEqual:allSpaces()]||!ownerMatches(target)||!fixtureConsoleAvailable())return 0;
    for(NSDictionary *row in pre){
        NSDictionary *fixture=row[@"fixture"];
        if(![row[@"cgOnScreen"] isEqual:@YES]||![fixture[@"main"] isEqual:@YES]||
           ![fixture[@"windowCount"] isEqual:@0]||![fixture[@"appCount"] isEqual:@0]||
           ![fixture[@"unassignedCount"] isEqual:@0]||![row[@"exactDockTileCount"] isEqual:@0])return 0;
    }
    r[@"visibleKeyObserved"]=@YES;r[@"freshVisibleKeyConfirmed"]=@(yellowNow());
    return deadline;
}
static NSDictionary *yellowHomeThenHide(NSMutableDictionary *target,AXUIElementRef receiver,YellowNumberReader reader,BOOL freshVisible) {
    NSDictionary *sibling=targets[1];uint64_t parked=[sibling[@"parking"] unsignedLongLongValue];
    NSArray *inventory=allSpaces();uint32_t required=NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID|NP_HIDDEN|NP_OWNED;
    NSMutableDictionary *r=[@{@"outcome":@"originalMinimizedNoFocusUnconfirmed",@"observed":@NO,
        @"productionQualification":@NO,@"inputUsedForRetirement":@NO,@"ordinaryHideAttempts":@0,@"clearAttempts":@0,
        @"keyboardExperiment":@"NOT_RUN",@"onscreenReappearance":@NO,@"originalHome":@(home.id),@"expectedParking":@(parked),
        @"target":target[@"number"],@"pid":target[@"pid"],@"birth":target[@"birth"],
        @"group":target[@"group"],@"siblingGroup":sibling[@"group"],@"member":target[@"member"],@"lifetime":target[@"lifetime"],
        @"generation":generation.UUIDString,@"epoch":@(epoch),@"originalInventory":inventory?:@[]} mutableCopy];
    if(!inventory||!parked||parked==home.id||![inventory containsObject:@(parked)]||
       ![target[@"group"] isEqual:sibling[@"group"]]||[target[@"member"] isEqual:sibling[@"member"]]||
       [target[@"lifetime"] isEqual:sibling[@"lifetime"]]||!fixtureConsoleAvailable())return r;
    r[@"source"]=freshVisible?@"freshVisibleKeyNoYellow":@"originalMinimizedHome";
    double deadline=freshVisible?yellowFreshKeyAtHome(r,target,receiver,reader,inventory):
        yellowRestoreOriginalAtHome(r,target,receiver,reader,inventory);
    if(deadline<=yellowNow())return r;
    NPRequest req=windowRequest(target);NPReceipt receipt={0};
    double remaining=deadline-yellowNow();if(remaining<=.001)return r;
    req.timeout_ms=(uint32_t)(remaining*1000);target[@"attempted"]=@YES;writeCount++;
    r[@"ordinaryHideAttempts"]=@1;r[@"hideBegan"]=@(yellowNow());
    NSMutableArray *progress=[NSMutableArray array];r[@"duringOrdinaryHide"]=progress;
    __block double next=0;__block BOOL unchanged=YES;
    yellowPollHeartbeat=^{
        if(yellowNow()>=next){
            NSDictionary *s=homeHideProgress(target);[progress addObject:s];
            unchanged=unchanged&&[s[@"contextUnchanged"] boolValue];next=yellowNow()+.075;
        }
    };
    BOOL accepted=requestBefore(&req,NP_HIDE,@"yellow-home-hide/one-ordinary-hide",&receipt,deadline);
    yellowPollHeartbeat=nil;
    r[@"hideEnded"]=@(yellowNow());r[@"ordinaryIntent"]=[[NSUUID alloc] initWithUUIDBytes:req.intent].UUIDString;
    r[@"hideStatus"]=@(receipt.status);r[@"hideDetail"]=@(receipt.detail);r[@"hideParking"]=@(receipt.native_id);
    r[@"outcome"]=@"ordinaryHideOrOriginalSlotUnconfirmed";
    if(!accepted||!yellowOwnedReceipt(&req,&receipt,NP_HIDDEN|NP_OWNED,parked)||receipt.owned!=targets.count)return r;
    target[@"parking"]=@(parked);target[@"hidden"]=@YES;
    if(!unchanged||![inventory isEqual:allSpaces()]){
        r[@"outcome"]=@"foregroundOrSpaceChangedDuringOrdinaryHide";return r;
    }
    NPRequest read=windowRequest(target);remaining=deadline-yellowNow();if(remaining<=.001)return r;
    read.timeout_ms=(uint32_t)(remaining*1000);
    BOOL readback=requestBefore(&read,NP_READBACK,@"yellow-home-hide/same-budget-readback",&receipt,deadline);
    r[@"readbackEnded"]=@(yellowNow());r[@"readbackStatus"]=@(receipt.status);r[@"readbackDetail"]=@(receipt.detail);
    r[@"outcome"]=@"ordinaryHiddenReadbackUnconfirmed";
    if(!readback||!yellowOwnedReceipt(&read,&receipt,required,parked)||receipt.owned!=targets.count)return r;
    NSMutableArray *hidden=[NSMutableArray array];r[@"hiddenSamples"]=hidden;
    double lastEnd=0,lastBeat=0;int lastState=0,consecutive=0;
    while(yellowNow()<deadline) {
        NSDictionary *s=yellowSample(target,receiver,reader);[hidden addObject:s];
        if(!homeHideContext(target,s[@"front"],inventory)||![s[@"homeCurrent"] boolValue]){
            r[@"outcome"]=@"foregroundOrSpaceChangedAfterOrdinaryHide";return r;
        }
        if([s[@"end"] doubleValue]>deadline)break;
        lastEnd=[s[@"end"] doubleValue];int state=homeHideHiddenFocus(s,target);
        NSDictionary *fixture=[s[@"fixture"] isKindOfClass:NSDictionary.class]?s[@"fixture"]:nil;
        if(freshVisible&&state==2&&(![fixture[@"key"] isEqual:@YES]||![fixture[@"main"] isEqual:@YES]))state=0;
        double beat=[fixture[@"uptime"] doubleValue];
        if(!state||state!=lastState){consecutive=0;lastBeat=0;}
        if(state&&beat>lastBeat&&beat>=[r[@"readbackEnded"] doubleValue]){consecutive++;lastBeat=beat;}
        lastState=state;
        pump(MIN(.045,MAX(0,deadline-yellowNow())));
    }
    r[@"lastInBudgetEnd"]=lastEnd?@(lastEnd):NSNull.null;
    r[@"unobservedTailMS"]=lastEnd?@((deadline-lastEnd)*1000):NSNull.null;
    r[@"finalDistinctSamples"]=@(consecutive);r[@"outcome"]=@"hiddenEndpointUnconfirmed";
    if(consecutive<2)return r;
    if(lastState==1){
        r[@"observed"]=@YES;r[@"outcome"]=@"sameFrontOwnerNoKeyAfterOrdinaryHide";return r;
    }
    if(lastState!=2)return r;
    // The physical/timing record above is sealed. Check the same hidden
    // receiver again on the far side of the deadline before sending F18.
    if(yellowNow()<deadline)pump(deadline-yellowNow());
    NSDictionary *fresh=yellowSample(target,receiver,reader);r[@"beforeIndependentKey"]=fresh;
    if([fresh[@"start"] doubleValue]<deadline||homeHideHiddenFocus(fresh,target)!=2||
       !homeHideContext(target,fresh[@"front"],inventory)||
       (freshVisible&&(![fresh[@"fixture"][@"key"] isEqual:@YES]||![fresh[@"fixture"][@"main"] isEqual:@YES])))return r;
    NSDictionary *routing=sendYellowKey(target,YES,NO,receiver,reader);r[@"independentRouting"]=routing;
    r[@"outcome"]=@"retainedLogicalFocusKeyboardUnknown";r[@"keyboardExperiment"]=@"ATTEMPTED";
    if(![routing[@"verified"] boolValue]||![routing[@"sent"] boolValue]||[routing[@"timestamp"] doubleValue]<deadline)return r;
    if([routing[@"receiverWindows"] isEqual:@[target[@"number"]]]){
        r[@"observed"]=@YES;r[@"outcome"]=@"hiddenOriginalReceivedKeyAfterOrdinaryHide";
    } else if([routing[@"receiverWindows"] count]==0&&[routing[@"appUnassignedDeliveries"] isEqual:@1]){
        r[@"outcome"]=@"unassignedRoutingAwaitingVisibleControl";
    }
    return r;
}
