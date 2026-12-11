// This diagnostic runs after the original guarded ticket has closed. The
// fixture acts only on its original NSWindow. It grants no foreign dispatch.
static BOOL yellowVisibilityCommand(NSDictionary *target,NSString *action,double deadline) {
    NSString *directory=target[@"directory"];
    NSDictionary *before=readJSON([directory stringByAppendingPathComponent:@"state.json"]);
    if(!ownerMatches(target)||![before[@"nonce"] isEqual:runNonce]||
       ![before[@"pid"] isEqual:target[@"pid"]]||![before[@"birth"] isEqual:target[@"birth"]]||yellowNow()>=deadline)return NO;
    NSInteger sequence=[before[@"commandSequence"] integerValue]+1;
    NSDictionary *request=@{@"nonce":runNonce,@"sequence":@(sequence),@"index":target[@"index"],@"action":action,
        @"pid":target[@"pid"],@"birth":target[@"birth"],@"number":target[@"number"],@"deadline":@(deadline)};
    NSData *data=[NSJSONSerialization dataWithJSONObject:request options:0 error:NULL];
    if(![data writeToFile:[directory stringByAppendingPathComponent:@"command.json"] options:NSDataWritingAtomic error:NULL])return NO;
    while(yellowNow()<deadline){
        NSDictionary *state=readJSON([directory stringByAppendingPathComponent:@"state.json"]);
        if(ownerMatches(target)&&[state[@"nonce"] isEqual:runNonce]&&[state[@"pid"] isEqual:target[@"pid"]]&&
           [state[@"birth"] isEqual:target[@"birth"]]&&[state[@"commandSequence"] integerValue]==sequence)return YES;
        pump(.025);
    }
    return NO;
}
static id yellowDockAttribute(AXUIElementRef item,CFStringRef key,CFTypeID type) {
    CFTypeRef raw=NULL;
    if(AXUIElementCopyAttributeValue(item,key,&raw)!=kAXErrorSuccess||!raw||CFGetTypeID(raw)!=type){
        if(raw)CFRelease(raw);
        return nil;
    }
    return CFBridgingRelease(raw);
}
// Match only the original nonce-bearing document title. Never log other titles.
// A missing list, inaccessible subrole or timeout cannot count as disappearance.
static NSInteger yellowFindOriginalDockTile(NSDictionary *target,id __autoreleasing *matched) {
    if(matched)*matched=nil;
    NSArray *docks=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    if(docks.count!=1)return -1;
    NSRunningApplication *dock=docks.firstObject;pid_t pid=dock.processIdentifier;uint64_t started=birth(pid);
    AXUIElementRef app=AXUIElementCreateApplication(pid);
    if(!app||!started){if(app)CFRelease(app);return -1;}
    NSArray *children=(AXUIElementSetMessagingTimeout(app,.08)==kAXErrorSuccess)?
        yellowDockAttribute(app,kAXChildrenAttribute,CFArrayGetTypeID()):nil;
    CFRelease(app);
    if(!children.count||children.count>64)return -1;
    NSRunningApplication *original=[NSRunningApplication runningApplicationWithProcessIdentifier:[target[@"pid"] intValue]];
    NSString *bundle=original.bundleIdentifier;
    if(!ownerMatches(target)||![@[@"com.holdsnow.stage-engine-fixture-a",@"com.holdsnow.stage-engine-fixture-b"] containsObject:bundle?:@""])return -1;
    NSString *title=[NSString stringWithFormat:@"Nearpane Fixture %@ %@ %@",runNonce.lowercaseString,bundle,target[@"index"]];
    NSInteger lists=0,apps=0,matches=0;id found=nil;
    for(id child in children) {
        if(CFGetTypeID((__bridge CFTypeRef)child)!=AXUIElementGetTypeID())return -1;
        AXUIElementRef element=(__bridge AXUIElementRef)child;
        NSString *role=yellowDockAttribute(element,kAXRoleAttribute,CFStringGetTypeID());
        if(!role)return -1;
        if(![role isEqual:(__bridge NSString *)kAXListRole])continue;
        lists++;
        NSArray *items=yellowDockAttribute(element,kAXChildrenAttribute,CFArrayGetTypeID());
        if(!items.count||items.count>256)return -1;
        for(id item in items) {
            if(CFGetTypeID((__bridge CFTypeRef)item)!=AXUIElementGetTypeID())return -1;
            AXUIElementRef e=(__bridge AXUIElementRef)item;
            NSString *subrole=yellowDockAttribute(e,kAXSubroleAttribute,CFStringGetTypeID());
            if(!subrole)return -1;
            if([subrole isEqual:(__bridge NSString *)kAXApplicationDockItemSubrole])apps++;
            if([subrole isEqual:(__bridge NSString *)kAXMinimizedWindowDockItemSubrole]){
                NSString *name=yellowDockAttribute(e,kAXTitleAttribute,CFStringGetTypeID());
                if(!name)return -1;
                if([name isEqual:title]){matches++;found=item;}
            }
        }
    }
    if(lists!=1||apps<=0||birth(pid)!=started)return -1;
    if(matched&&matches==1)*matched=found;
    return matches;
}
static NSInteger yellowOriginalDockTiles(NSDictionary *target) {
    return yellowFindOriginalDockTile(target,NULL);
}
static NSDictionary *yellowVisibilitySample(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    double start=yellowNow();
    NSDictionary *opening=yellowFront(target,receiver,reader),*binding=yellowReceiver(target,receiver,reader);
    NSDictionary *fixture=yellowFixture(target);
    uint64_t spaces[128],members[8192],e=0;
    uint32_t number=[target[@"number"] unsignedIntValue];
    int forward=np_stage_membership(connection,number,spaces,128),reverse=np_stage_occupants(connection,home.id,members,8192);
    int matches=0;for(int i=0;i<reverse;i++)if(members[i]==number)matches++;
    NPStageWindow cg={0};int cgRead=np_stage_window(number,&cg);
    BOOL validCG=cgRead==0;
    if(cgRead==1){
        validCG=cg.pid==[target[@"pid"] intValue]&&cg.birth==[target[@"birth"] unsignedLongLongValue]&&cg.layer_zero==1;
        for(int i=0;i<4;i++)validCG=validCG&&isfinite(cg.rect[i])&&fabs(cg.rect[i]-[target[@"frame"][i] doubleValue])<=1;
    }
    NPStageDesktop desks[512];int n=np_stage_desktops(connection,desks,512),current=0;BOOL same=NO;
    for(int i=0;i<n;i++)if(desks[i].current&&!desks[i].kind){
        current++;same=desks[i].id==home.id&&!memcmp(home.uuid,desks[i].uuid,16)&&!memcmp(home.display,desks[i].display,16);
    }
    NSInteger tiles=yellowOriginalDockTiles(target);
    NSMutableArray *others=[NSMutableArray array];BOOL bystanders=YES;
    for(NSDictionary *other in targets)if(other!=target){
        BOOL visible=![other[@"hidden"] boolValue];
        NSDictionary *row=observe(other,visible?home.id:[other[@"parking"] unsignedLongLongValue],visible);
        [others addObject:row];bystanders=bystanders&&[row[@"verified"] boolValue];
    }
    NSDictionary *closing=yellowFront(target,receiver,reader);
    BOOL noFocus=yellowKeyFront(opening,target,YES)&&yellowKeyFront(closing,target,YES)&&
        [fixture[@"active"] isEqual:@YES]&&[fixture[@"key"] isEqual:@NO]&&[fixture[@"main"] isEqual:@NO];
    BOOL originalFocus=yellowKeyFront(opening,target,NO)&&yellowKeyFront(closing,target,NO)&&
        [fixture[@"active"] isEqual:@YES]&&[fixture[@"key"] isEqual:@YES];
    BOOL currentEpoch=np_engine_epoch(engine,&e)==NP_OK&&e==epoch;
    BOOL bound=(noFocus||originalFocus)&&[binding[@"originalIdentity"] boolValue]&&[binding[@"frameMatches"] boolValue]&&
        [binding[@"minimized"] isKindOfClass:NSNumber.class]&&[binding[@"minimized"] isEqual:fixture[@"miniaturized"]]&&
        currentEpoch&&current==1&&same&&bystanders&&validCG;
    BOOL known=bound&&forward==1&&spaces[0]==home.id&&reverse>=0&&matches==1;
    BOOL removed=bound&&forward==0&&reverse>=0&&matches==0;
    return @{@"start":@(start),@"end":@(yellowNow()),@"known":@(known),@"confirmedMissingMembership":@(removed),@"noFocus":@(noFocus),@"originalFocus":@(originalFocus),
        @"openingFront":opening,@"closingFront":closing,@"originalAX":binding,@"fixture":fixture?:NSNull.null,
        @"epoch":@(e),@"originalDesktopCurrent":@(same&&current==1),@"windowSpaceCount":@(forward),
        @"space":forward==1?@(spaces[0]):NSNull.null,@"homeOccupantCount":@(reverse),@"homeMatches":@(matches),
        @"cgRead":@(cgRead),@"cgOnScreen":cgRead==1?@(cg.onboard):NSNull.null,@"exactDockTileCount":@(tiles),@"bystanders":others};
}
static NSArray *yellowVisibilityPair(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader,double deadline) {
    NSDictionary *first=yellowVisibilitySample(target,receiver,reader);
    if(yellowNow()>=deadline)return @[first];
    pump(.080);
    if(yellowNow()>=deadline)return @[first];
    return @[first,yellowVisibilitySample(target,receiver,reader)];
}
static BOOL yellowVisibilityKnown(NSArray *reads,double after,double deadline,NSString *proof) {
    if(reads.count!=2)return NO;
    NSDictionary *first=reads.firstObject,*last=reads.lastObject;
    return [first[proof] boolValue]&&[last[proof] boolValue]&&[first[@"start"] doubleValue]>=after&&
        [first[@"fixture"][@"uptime"] doubleValue]>=after&&
        [last[@"fixture"][@"uptime"] doubleValue]>[first[@"fixture"][@"uptime"] doubleValue]&&
        [last[@"start"] doubleValue]>=[first[@"end"] doubleValue]&&[last[@"end"] doubleValue]<=deadline;
}
static BOOL yellowVisibilityBoth(NSArray *reads,BOOL minimized,BOOL noFocus) {
    for(NSDictionary *s in reads)if(![s[@"originalAX"][@"minimized"] isEqual:@(minimized)]||
        ![s[noFocus?@"noFocus":@"originalFocus"] isEqual:@YES])return NO;
    return reads.count==2;
}
static NSDictionary *yellowOwnerVisibility(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader,NSDictionary *ticket) {
    NSMutableDictionary *r=[@{@"outcome":@"guardedOriginalTicketUnconfirmed",@"observed":@NO,
        @"orderRequested":@NO,@"clearAttempts":@0,@"keyEvents":@0,@"usedForRetirement":@NO,
        @"scope":@"originalWindowOnOrdinaryHomeAfterGuardedTicket",@"ownerAPI":@"NSWindow(NSScripting).setIsVisible:"} mutableCopy];
    if(![ticket[@"guardedReturn"][@"verified"] boolValue]||![ticket[@"outcome"] isEqual:@"nativeMinimizationPreservedWithoutHandoff"])return r;
    double expired=[ticket[@"deadline"] doubleValue];if(yellowNow()<expired+.08)pump(expired+.08-yellowNow());
    double start=yellowNow(),deadline=start+3;
    r[@"start"]=@(start);r[@"deadline"]=@(deadline);r[@"originalDeadline"]=@(expired);
    r[@"outcome"]=@"freshMinimizedSourceUnconfirmed";
    if(start<expired||!fixtureConsoleAvailable())return r;
    // The fixture heartbeat can predate start but both independent reads and
    // both underlying owner heartbeats must be after the old ticket.
    NSArray *before=yellowVisibilityPair(target,receiver,reader,deadline);r[@"before"]=before;
    if(!yellowVisibilityKnown(before,expired,deadline,@"known")||!yellowVisibilityBoth(before,YES,YES))return r;
    r[@"outcome"]=@"ownerVisibilityWriteUnconfirmed";r[@"orderRequested"]=@YES;
    if(!yellowVisibilityCommand(target,@"probeSetOriginalInvisible",deadline))return r;
    double ack=yellowNow();r[@"ownerAcknowledged"]=@(ack);pump(.08);
    NSArray *after=yellowVisibilityPair(target,receiver,reader,deadline);r[@"afterOwnerVisibility"]=after;
    r[@"outcome"]=@"ownerVisibilityReadbackIncomplete";
    if(yellowVisibilityKnown(after,ack,deadline,@"confirmedMissingMembership")){
        r[@"observed"]=@YES;r[@"outcome"]=@"ownerSetterRemovedOriginalHomeMembership";
        return r;
    }
    if(!yellowVisibilityKnown(after,ack,deadline,@"known"))return r;
    if(yellowVisibilityBoth(after,YES,YES)) {
        // Only this initial original-window state authorizes one AX write.
        // No foreign app is activated; no input is posted.
        Boolean settable=false;AXError check=AXUIElementIsAttributeSettable(receiver,kAXMinimizedAttribute,&settable);
        r[@"clearSettableRead"]=@(check);r[@"clearSettable"]=@(settable);
        NSDictionary *fresh=yellowVisibilitySample(target,receiver,reader);r[@"immediatelyBeforeClear"]=fresh;
        if(check!=kAXErrorSuccess||!settable||![fresh[@"known"] boolValue]||![fresh[@"noFocus"] boolValue]||
           ![fresh[@"originalAX"][@"minimized"] isEqual:@YES]||!ownerMatches(target)||!fixtureConsoleAvailable()||yellowNow()>=deadline)return r;
        r[@"clearAttempts"]=@1;r[@"clearBegan"]=@(yellowNow());
        AXError code=AXUIElementSetAttributeValue(receiver,kAXMinimizedAttribute,kCFBooleanFalse);
        ack=yellowNow();r[@"clearCode"]=@(code);r[@"clearEnded"]=@(ack);
        if(ack>=deadline)return r;
        pump(.08);
        after=yellowVisibilityPair(target,receiver,reader,deadline);r[@"afterAXClear"]=after;
        if(!yellowVisibilityKnown(after,ack,deadline,@"known"))return r;
        if(code!=kAXErrorSuccess){
            r[@"outcome"]=@"originalMinimizedSetterReturnedError";
            r[@"observed"]=@(code!=kAXErrorCannotComplete&&yellowVisibilityBoth(after,YES,YES));return r;
        }
    }
    BOOL cleared=yellowVisibilityBoth(after,NO,YES),regained=yellowVisibilityBoth(after,NO,NO);
    if(!cleared&&!regained){
        if([r[@"clearAttempts"] isEqual:@1]&&yellowVisibilityBoth(after,YES,YES)){
            r[@"observed"]=@YES;r[@"outcome"]=@"clearAcknowledgedOriginalStillMinimized";
        }
        return r;
    }
    r[@"outcome"]=cleared?@"clearWithOriginalAppNoFocusedWindow":@"clearWithOriginalDocumentFocused";
    BOOL tilesGone=YES,offscreen=YES;
    for(NSDictionary *s in before)tilesGone=tilesGone&&[s[@"exactDockTileCount"] isEqual:@1];
    for(NSDictionary *s in after){
        tilesGone=tilesGone&&[s[@"exactDockTileCount"] isEqual:@0];
        offscreen=offscreen&&([s[@"cgOnScreen"] isEqual:@NO]||[s[@"cgRead"] isEqual:@0]);
    }
    r[@"originalDockTileDisappearanceProven"]=@(tilesGone);r[@"noOnScreenSurface"]=@(offscreen);
    r[@"observed"]=@YES;return r;
}
