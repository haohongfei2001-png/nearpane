// A separate owner-only experiment. Its input evidence is sealed on disk
// before the original NSWindow visibility change, with no input following the seal.
static BOOL parkedOwnerCountsMatch(NSArray *after,NSArray *current) {
    if(after.count!=targets.count||current.count!=targets.count)return NO;
    for(NSUInteger i=0;i<targets.count;i++)
        for(NSString *key in @[@"pid",@"birth",@"number",@"marker",@"appCount",@"windowCount",@"unassignedCount"])
            if(![after[i][key] isEqual:current[i][key]])return NO;
    return YES;
}
static NSDictionary *parkedOwnerSample(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader) {
    NSDictionary *s=yellowSample(target,receiver,reader);
    uint32_t number=[target[@"number"] unsignedIntValue];uint64_t park=[target[@"parking"] unsignedLongLongValue];
    uint64_t f[128],reverse[8192];int n=np_stage_membership(connection,number,f,128),c=np_stage_occupants(connection,park,reverse,8192);
    int matches=0;for(int i=0;i<c;i++)if(reverse[i]==number)matches++;
    NPStageWindow cg={0};int cgRead=np_stage_window(number,&cg);
    BOOL ownedCG=cgRead==1&&cg.pid==[target[@"pid"] intValue]&&cg.birth==[target[@"birth"] unsignedLongLongValue]&&cg.layer_zero==1;
    for(int i=0;i<4;i++)ownedCG=ownedCG&&isfinite(cg.rect[i])&&fabs(cg.rect[i]-[target[@"frame"][i] doubleValue])<=1;
    NSInteger tile=yellowOriginalDockTiles(target);NSArray *inventory=allSpaces();
    return @{@"sample":s,@"end":@(yellowNow()),@"windowSpaceCount":@(n),@"windowSpace":n==1?@(f[0]):NSNull.null,
        @"parkedOccupantRead":@(c),@"parkedMatches":@(matches),@"cgRead":@(cgRead),@"cgOnScreen":cgRead==1?@(cg.onboard):NSNull.null,
        @"cgOriginalAndFrame":@(ownedCG),@"dockTile":@(tile),@"currentSpaces":inventory?:NSNull.null};
}
static NSDictionary *yellowParkedOwner(NSDictionary *target,AXUIElementRef receiver,YellowNumberReader reader,NSDictionary *prior) {
    NSDictionary *key=prior[@"independentRouting"];NSArray *inventory=allSpaces();
    NSMutableDictionary *r=[@{@"outcome":@"hiddenOriginalKeyboardUnconfirmed",@"observed":@NO,@"ownerWrites":@0,
        @"scope":@"originalDisposableOwnerNSWindowOnly",@"inputEventsAfterSeal":@0,@"usedForRetirement":@NO,
        @"pid":target[@"pid"],@"birth":target[@"birth"],@"window":target[@"number"],@"frame":target[@"frame"]} mutableCopy];
    double expired=[prior[@"deadline"] doubleValue];
    if(![prior[@"observed"] boolValue]||![prior[@"outcome"] isEqual:@"hiddenOriginalReceivedKeyAfterOrdinaryHide"]||
       ![key[@"sent"] boolValue]||![key[@"verified"] boolValue]||![key[@"receiverWindows"] isEqual:@[target[@"number"]]]||
       ![key[@"appDeliveries"] isEqual:@1]||![key[@"appUnassignedDeliveries"] isEqual:@0]||
       [key[@"timestamp"] doubleValue]<expired||![target[@"hidden"] boolValue]||!inventory)return r;
    double seal=yellowNow();
    NSDictionary *sealed=@{@"nonce":runNonce,@"sealed":@(seal),@"originalExperiment":prior};
    NSString *path=[outDirectory stringByAppendingPathComponent:@"parked-owner-sealed-input.json"];
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:sealed options:NSJSONWritingSortedKeys error:NULL];
    if(!bytes||![bytes writeToFile:path options:NSDataWritingAtomic error:NULL]||![sealed isEqual:readJSON(path)])return r;
    r[@"sealed"]=@(seal);r[@"originalDeadline"]=@(expired);r[@"originalKeyboardTimestamp"]=key[@"timestamp"];
    double start=yellowNow(),deadline=start+3;r[@"start"]=@(start);r[@"deadline"]=@(deadline);
    r[@"originalSpaces"]=inventory;r[@"parked"]=target[@"parking"];r[@"home"]=@(home.id);
    pump(.08);
    NSDictionary *before=parkedOwnerSample(target,receiver,reader);r[@"before"]=before;
    NSDictionary *s=before[@"sample"],*fixture=s[@"fixture"];
    r[@"outcome"]=@"freshOriginalParkedKeyUnconfirmed";
    if(homeHideHiddenFocus(s,target)!=2||![fixture[@"key"] isEqual:@YES]||![fixture[@"main"] isEqual:@YES]||
       [fixture[@"uptime"] doubleValue]<seal||![before[@"currentSpaces"] isEqual:inventory]||
       ![before[@"windowSpace"] isEqual:target[@"parking"]]||![before[@"parkedMatches"] isEqual:@1]||
       !parkedOwnerCountsMatch(key[@"after"],yellowCounts())||!ownerMatches(target)||!fixtureConsoleAvailable()||yellowNow()>=deadline)return r;
    r[@"ownerWrites"]=@1;r[@"outcome"]=@"parkedOwnerCommandUnconfirmed";r[@"ownerActionBegan"]=@(yellowNow());
    if(!yellowVisibilityCommand(target,@"probeSetParkedKeyInvisible",deadline))return r;
    double ack=yellowNow();r[@"ownerAcknowledged"]=@(ack);
    NSMutableArray *after=[NSMutableArray array];r[@"after"]=after;
    int state=0,consecutive=0;double previousBeat=ack;
    while(yellowNow()+.20<deadline&&after.count<10){
        pump(.10);
        NSDictionary *row=parkedOwnerSample(target,receiver,reader);[after addObject:row];
        NSDictionary *physical=row[@"sample"];
        if(![row[@"currentSpaces"] isEqual:inventory]||!homeHideContext(target,physical[@"front"],inventory))break;
        if(yellowNow()>deadline)break;
        int current=homeHideHiddenFocus(physical,target);
        if(![row[@"windowSpace"] isEqual:target[@"parking"]]||![row[@"parkedMatches"] isEqual:@1]||
           ![row[@"cgOnScreen"] isEqual:@NO]||![row[@"dockTile"] isEqual:before[@"dockTile"]]||
           [row[@"dockTile"] integerValue]<0)current=0;
        NSDictionary *owner=[physical[@"fixture"] isKindOfClass:NSDictionary.class]?physical[@"fixture"]:nil;
        if(current==2&&(![owner[@"key"] isEqual:@YES]||![owner[@"main"] isEqual:@YES]))current=0;
        // A successful zero forward list and the original slot excluding this
        // exact window are a distinct negative result. Missing AX/CG evidence
        // alone never means that the original left the slot.
        if(!current&&[row[@"windowSpaceCount"] isEqual:@0]&&[row[@"parkedOccupantRead"] integerValue]>=0&&
           [row[@"parkedMatches"] isEqual:@0]&&[physical[@"homeOccupantCount"] integerValue]>=0&&
           [physical[@"originalReceiver"][@"verified"] boolValue]&&[physical[@"homeCurrent"] boolValue]&&
           [physical[@"epoch"] isEqual:@(epoch)]&&[physical[@"front"][@"known"] boolValue]&&[owner[@"active"] isEqual:@YES]&&
           ([row[@"cgRead"] isEqual:@0]||[row[@"cgOriginalAndFrame"] boolValue])){
            BOOL unchanged=YES;
            for(NSDictionary *item in physical[@"physical"]){
                NSDictionary *read=item[@"read"];
                if([item[@"homeListsWindow"] boolValue]||(![read[@"number"] isEqual:target[@"number"]]&&![read[@"verified"] boolValue]))unchanged=NO;
            }
            if(unchanged)current=3;
        }
        if(state!=current||!current)consecutive=0;
        double beat=[owner[@"uptime"] doubleValue];
        if(current&&beat>previousBeat){consecutive++;previousBeat=beat;}
        state=current;
        if(consecutive>=2)break;
    }
    r[@"ended"]=@(yellowNow());r[@"distinctEndpointSamples"]=@(consecutive);
    BOOL noNewInput=parkedOwnerCountsMatch(key[@"after"],yellowCounts());r[@"countsUnchanged"]=@(noNewInput);
    r[@"outcome"]=@"parkedOwnerEndpointIncomplete";
    if(!noNewInput||consecutive<2||yellowNow()>deadline)return r;
    r[@"observed"]=@YES;
    if(state==3){r[@"outcome"]=@"parkedOwnerRemovedOriginalHiddenMembership";return r;}
    r[@"outcome"]=state==1?@"parkedOwnerLostKeyWithHiddenMembershipAndFrame":@"parkedOwnerRetainedKeyWithHiddenMembershipAndFrame";
    return r;
}
