// Optional cross-process AX action on the retained original document only.
// The guarded retirement is sealed before this independent experiment starts.
static NSDictionary *yellowActions(AXUIElementRef receiver,CFStringRef action) {
    CFArrayRef raw=NULL;
    AXError code=AXUIElementCopyActionNames(receiver,&raw);
    NSArray *names=CFBridgingRelease(raw);
    BOOL valid=code==kAXErrorSuccess&&[names isKindOfClass:NSArray.class]&&names.count<=128;
    for(id item in valid?names:@[])if(![item isKindOfClass:NSString.class]){valid=NO;break;}
    return @{@"code":@(code),@"valid":@(valid),@"names":valid?names:NSNull.null,
        @"advertised":[NSNumber numberWithBool:valid&&[names containsObject:(__bridge NSString *)action]]};
}

static NSString *yellowRaiseEndpoint(NSArray *pair,double after,double deadline) {
    if(!yellowVisibilityKnown(pair,after,deadline,@"known"))return nil;
    NSDictionary *first=pair.firstObject,*last=pair.lastObject;
    NSInteger tiles=[first[@"exactDockTileCount"] integerValue];
    if(tiles<0||tiles>1||![first[@"exactDockTileCount"] isEqual:last[@"exactDockTileCount"]])return nil;
    BOOL offscreen=YES,onscreen=YES;
    for(NSDictionary *s in pair) {
        offscreen=offscreen&&([s[@"cgRead"] isEqual:@0]||[s[@"cgOnScreen"] isEqual:@NO]);
        onscreen=onscreen&&[s[@"cgRead"] isEqual:@1]&&[s[@"cgOnScreen"] isEqual:@YES];
    }
    if(yellowVisibilityBoth(pair,YES,YES)&&offscreen)return @"originalRemainedMinimized";
    if(yellowVisibilityBoth(pair,NO,YES)&&offscreen)return @"originalClearedOffscreenWithoutFocus";
    if(yellowVisibilityBoth(pair,NO,NO)&&onscreen)return @"originalClearedVisibleWithFocus";
    if(yellowVisibilityBoth(pair,NO,YES)&&onscreen)return @"originalClearedVisibleWithoutFocus";
    if(yellowVisibilityBoth(pair,NO,NO)&&offscreen)return @"originalClearedOffscreenWithFocus";
    return nil;
}

static NSDictionary *yellowRaiseOriginal(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader,NSDictionary *ticket) {
    NSMutableDictionary *r=[@{@"outcome":@"guardedOriginalTicketUnconfirmed",@"observed":@NO,
        @"action":(__bridge NSString *)kAXRaiseAction,@"attempts":@0,@"inputEvents":@0,@"usedForRetirement":@NO,
        @"pid":target[@"pid"],@"birth":target[@"birth"],@"window":target[@"number"],@"home":@(home.id),
        @"originalFrame":target[@"frame"],@"generation":generation.UUIDString,@"epoch":@(epoch)} mutableCopy];
    if(![ticket[@"guardedReturn"][@"verified"] boolValue]||![ticket[@"outcome"] isEqual:@"nativeMinimizationPreservedWithoutHandoff"])return r;
    double expired=[ticket[@"deadline"] doubleValue];
    if(yellowNow()<expired+.08)pump(expired+.08-yellowNow());
    double start=yellowNow(),deadline=start+3;r[@"start"]=@(start);r[@"deadline"]=@(deadline);r[@"originalDeadline"]=@(expired);
    NSArray *inventory=allSpaces();r[@"startingSpaces"]=inventory?:NSNull.null;
    r[@"outcome"]=@"originalMinimizedSourceUnconfirmed";
    if(!inventory||start<expired||!fixtureConsoleAvailable()||!ownerMatches(target))return r;
    NSArray *before=yellowVisibilityPair(target,receiver,reader,deadline);r[@"before"]=before;
    if(![yellowRaiseEndpoint(before,expired,deadline) isEqual:@"originalRemainedMinimized"])return r;

    NSDictionary *catalog=yellowActions(receiver,kAXRaiseAction);r[@"originalActionNames"]=catalog;
    NSDictionary *fresh=yellowVisibilitySample(target,receiver,reader);r[@"immediatelyBefore"]=fresh;
    if(![catalog[@"valid"] boolValue]||![fresh[@"known"] boolValue]||![fresh[@"noFocus"] boolValue]||
       ![fresh[@"originalAX"][@"minimized"] isEqual:@YES]||!([fresh[@"cgRead"] isEqual:@0]||[fresh[@"cgOnScreen"] isEqual:@NO])||
       ![fresh[@"exactDockTileCount"] isEqual:before.lastObject[@"exactDockTileCount"]]||
       ![inventory isEqual:allSpaces()]||!ownerMatches(target)||!fixtureConsoleAvailable()||yellowNow()>=deadline){
        r[@"outcome"]=@"originalActionCatalogOrBindingUnconfirmed";return r;
    }
    BOOL advertised=[catalog[@"advertised"] boolValue]; AXError code=kAXErrorSuccess;
    if(advertised){
        r[@"attempts"]=@1;r[@"actionBegan"]=@(yellowNow());
        code=AXUIElementPerformAction(receiver,kAXRaiseAction);
        r[@"actionCode"]=@(code);
    }
    double end=yellowNow();r[@"actionBoundaryEnded"]=@(end);r[@"outcome"]=@"originalRaiseEndpointUnconfirmed";
    if(end+.20>=deadline)return r;
    pump(.10);
    r[@"early"]=yellowVisibilityPair(target,receiver,reader,deadline);
    // No retry of the action. Observe the endpoint independently again after animation.
    double waitUntil=MIN(deadline-.50,end+1.25);
    if(yellowNow()<waitUntil)pump(waitUntil-yellowNow());
    NSArray *late=yellowVisibilityPair(target,receiver,reader,deadline);r[@"after"]=late;
    NSString *state=yellowRaiseEndpoint(late,end,deadline);
    NSDictionary *finalCatalog=yellowActions(receiver,kAXRaiseAction);r[@"finalActionNames"]=finalCatalog;
    r[@"ended"]=@(yellowNow());r[@"endingSpaces"]=allSpaces()?:NSNull.null;
    if(!state||![r[@"endingSpaces"] isEqual:inventory]||!ownerMatches(target)||yellowNow()>deadline)return r;
    r[@"endpoint"]=state;
    if(!advertised){
        if(![finalCatalog[@"valid"] boolValue]||[finalCatalog[@"advertised"] boolValue]||![state isEqual:@"originalRemainedMinimized"])return r;
        r[@"outcome"]=@"originalWindowDidNotAdvertiseRaise";
    } else if(code==kAXErrorSuccess)r[@"outcome"]=@"advertisedRaiseReturnedSuccess";
    else if((code==kAXErrorActionUnsupported||code==kAXErrorNotImplemented)&&[state isEqual:@"originalRemainedMinimized"])
        r[@"outcome"]=@"advertisedRaiseRejected";
    else return r;
    r[@"observed"]=@YES;return r;
}
