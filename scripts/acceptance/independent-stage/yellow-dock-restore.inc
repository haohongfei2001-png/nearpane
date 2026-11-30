// A nonce-bearing title locates a candidate Dock item. Only a public AX
// relationship to the retained original can establish foreign action authority.
static NSDictionary *dockOriginalLink(AXUIElementRef tile,CFStringRef attr,BOOL array,
                                     AXUIElementRef original,NSDictionary *target,YellowNumberReader reader) {
    CFTypeRef raw=NULL;AXError code=AXUIElementCopyAttributeValue(tile,attr,&raw);
    BOOL absent=(code==kAXErrorAttributeUnsupported||code==kAXErrorNoValue)&&!raw;
    BOOL typed=code==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==(array?CFArrayGetTypeID():AXUIElementGetTypeID());
    NSArray *values=typed?(array?(__bridge NSArray *)raw:@[(__bridge id)raw]):@[];
    BOOL complete=absent||(typed&&values.count<=64);int equal=0,other=0;
    pid_t owner=0;CGWindowID number=0;AXError pidCode=kAXErrorFailure,numCode=kAXErrorFailure;
    for(id value in complete?values:@[]){
        if(CFGetTypeID((__bridge CFTypeRef)value)!=AXUIElementGetTypeID()){complete=NO;break;}
        if(!CFEqual((__bridge CFTypeRef)value,original)){other++;continue;}
        equal++;
        AXUIElementRef linked=(__bridge AXUIElementRef)value;
        pidCode=AXUIElementGetPid(linked,&owner);numCode=reader(linked,&number);
        if(pidCode!=kAXErrorSuccess||numCode!=kAXErrorSuccess||
           owner!=[target[@"pid"] intValue]||number!=[target[@"number"] unsignedIntValue]||!ownerMatches(target))complete=NO;
    }
    if(raw)CFRelease(raw);
    BOOL unique=complete&&equal==1&&other==0;
    return @{@"code":@(code),@"count":@(values.count),@"complete":@(complete),@"equalOriginal":@(equal),@"nonmatching":@(other),
        @"originalPidCode":equal?@(pidCode):NSNull.null,@"originalPID":equal?@(owner):NSNull.null,
        @"originalWindowCode":equal?@(numCode):NSNull.null,@"originalWindow":equal?@(number):NSNull.null,@"uniqueOriginal":@(unique)};
}
static NSDictionary *dockOriginalBinding(NSDictionary *target,AXUIElementRef original,YellowNumberReader reader,id __autoreleasing *selected) {
    *selected=nil;id item=nil;double start=yellowNow();
    NSInteger count=yellowFindOriginalDockTile(target,&item);
    NSMutableDictionary *r=[@{@"start":@(start),@"status":@"unknown",@"candidateCount":@(count)} mutableCopy];
    if(count!=1||!item){if(count==0)r[@"status"]=@"noStandaloneTile";return r;}
    AXUIElementRef tile=(__bridge AXUIElementRef)item;pid_t dock=0;
    AXError ownerRead=AXUIElementGetPid(tile,&dock);uint64_t started=birth(dock);
    NSArray *docks=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    r[@"dockPIDRead"]=@(ownerRead);r[@"dockPID"]=@(dock);r[@"dockBirth"]=@(started);
    if(ownerRead!=kAXErrorSuccess||!started||docks.count!=1||[(NSRunningApplication *)docks.firstObject processIdentifier]!=dock||
       AXUIElementSetMessagingTimeout(tile,.10)!=kAXErrorSuccess)return r;
    CFArrayRef raw=NULL;AXError attrs=AXUIElementCopyAttributeNames(tile,&raw);
    NSArray *names=CFBridgingRelease(raw);
    r[@"attributeNamesCode"]=@(attrs);
    if(attrs!=kAXErrorSuccess||![names isKindOfClass:NSArray.class]||names.count>128)return r;
    for(id name in names)if(![name isKindOfClass:NSString.class])return r;
    r[@"attributeNames"]=names;
    NSMutableDictionary *links=[NSMutableDictionary dictionary];r[@"links"]=links;
    BOOL exact=NO,complete=YES;
    for(NSString *attr in @[(__bridge NSString *)kAXWindowAttribute,(__bridge NSString *)kAXTopLevelUIElementAttribute,
                           (__bridge NSString *)kAXLinkedUIElementsAttribute]){
        NSDictionary *link=dockOriginalLink(tile,(__bridge CFStringRef)attr,[attr isEqual:(__bridge NSString *)kAXLinkedUIElementsAttribute],original,target,reader);
        links[attr]=link;complete=complete&&[link[@"complete"] boolValue];
        exact=exact||[link[@"uniqueOriginal"] boolValue];
        // An array that names the original among other objects cannot
        // authorize a unique action even if another relation matches it.
        if([link[@"equalOriginal"] intValue]>0&&![link[@"uniqueOriginal"] boolValue])complete=NO;
    }
    NSDictionary *actions=yellowActions(tile,kAXPressAction);r[@"actions"]=actions;r[@"end"]=@(yellowNow());
    if(!complete||![actions[@"valid"] boolValue]||!ownerMatches(target)||birth(dock)!=started)return r;
    r[@"status"]=!exact?@"noExactPublicLink":(![actions[@"advertised"] boolValue]?@"noAdvertisedPress":@"ready");
    *selected=item;return r;
}
static NSDictionary *yellowDockRestore(NSDictionary *target,AXUIElementRef original,YellowNumberReader reader,NSDictionary *ticket) {
    NSMutableDictionary *r=[@{@"observed":@NO,@"outcome":@"guardedOriginalTicketUnconfirmed",@"attempts":@0,@"inputEvents":@0,
        @"usedForRetirement":@NO,@"window":target[@"number"],@"pid":target[@"pid"],@"birth":target[@"birth"],@"frame":target[@"frame"]} mutableCopy];
    if(![ticket[@"guardedReturn"][@"verified"] boolValue]||![ticket[@"outcome"] isEqual:@"nativeMinimizationPreservedWithoutHandoff"])return r;
    double expired=[ticket[@"deadline"] doubleValue];if(yellowNow()<expired+.08)pump(expired+.08-yellowNow());
    double begin=yellowNow(),deadline=begin+3;r[@"start"]=@(begin);r[@"deadline"]=@(deadline);r[@"originalDeadline"]=@(expired);
    NSArray *inventory=allSpaces();r[@"startingSpaces"]=inventory?:NSNull.null;
    r[@"outcome"]=@"originalMinimizedSourceUnconfirmed";
    if(begin<expired||!inventory||!ownerMatches(target)||!fixtureConsoleAvailable())return r;
    NSArray *before=yellowVisibilityPair(target,original,reader,deadline);r[@"before"]=before;
    if(![yellowRaiseEndpoint(before,expired,deadline) isEqual:@"originalRemainedMinimized"])return r;
    id first=nil,last=nil;
    NSDictionary *a=dockOriginalBinding(target,original,reader,&first);r[@"firstBinding"]=a;
    pump(.08);
    NSDictionary *fresh=yellowVisibilitySample(target,original,reader);r[@"immediatelyBefore"]=fresh;
    NSDictionary *b=dockOriginalBinding(target,original,reader,&last);r[@"secondBinding"]=b;
    BOOL same=first&&last&&CFEqual((__bridge CFTypeRef)first,(__bridge CFTypeRef)last)&&
        [a[@"dockPID"] isEqual:b[@"dockPID"]]&&[a[@"dockBirth"] isEqual:b[@"dockBirth"]];
    r[@"sameDockAXObject"]=@(same);NSString *status=b[@"status"];
    r[@"outcome"]=@"dockOriginalBindingUnconfirmed";
    if(![a[@"status"] isEqual:status]||[status isEqual:@"unknown"]||(![status isEqual:@"noStandaloneTile"]&&!same)||
       ![a[@"candidateCount"] isEqual:before.firstObject[@"exactDockTileCount"]]||
       ![b[@"candidateCount"] isEqual:fresh[@"exactDockTileCount"]]||![fresh[@"known"] boolValue]||
       ![fresh[@"noFocus"] boolValue]||![fresh[@"originalAX"][@"minimized"] isEqual:@YES]||
       !([fresh[@"cgRead"] isEqual:@0]||[fresh[@"cgOnScreen"] isEqual:@NO])||
       ![inventory isEqual:allSpaces()]||!ownerMatches(target)||!fixtureConsoleAvailable()||yellowNow()>=deadline)return r;
    BOOL ready=[status isEqual:@"ready"];
    if(ready){
        // Both candidate, identity and advertised action must still be exact.
        // Only this Dock item receives AXPress. There are no mouse or key events.
        r[@"attempts"]=@1;r[@"actionStart"]=@(yellowNow());
        AXError action=AXUIElementPerformAction((__bridge AXUIElementRef)last,kAXPressAction);r[@"actionCode"]=@(action);
    }
    double end=yellowNow();r[@"actionBoundaryEnded"]=@(end);r[@"outcome"]=@"dockEndpointUnconfirmed";
    if(end+.2>=deadline)return r;
    pump(.10);r[@"early"]=yellowVisibilityPair(target,original,reader,deadline);
    double until=MIN(deadline-.50,end+1.15);if(yellowNow()<until)pump(until-yellowNow());
    NSArray *late=yellowVisibilityPair(target,original,reader,deadline);r[@"after"]=late;
    NSString *endpoint=yellowRaiseEndpoint(late,end,deadline);
    r[@"endingSpaces"]=allSpaces()?:NSNull.null;r[@"ended"]=@(yellowNow());
    if(!endpoint||![r[@"endingSpaces"] isEqual:inventory]||!ownerMatches(target)||yellowNow()>deadline)return r;
    r[@"endpoint"]=endpoint;
    if(!ready&&![endpoint isEqual:@"originalRemainedMinimized"])return r;
    r[@"observed"]=@YES;r[@"outcome"]=ready?@"originalEndpointAfterOneExactDockPressAttempt":status;return r;
}
