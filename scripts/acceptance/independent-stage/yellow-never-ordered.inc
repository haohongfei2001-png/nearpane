// An independent hosted-only experiment on fixture B's real, never-shown
// document and nonactivating panel. Keep before, during, and after facts even
// when a control cannot be addressed externally or another surface changes.
static NSDictionary *neverOrderedProjection(NSDictionary *row, NSDictionary *t) {
    NSArray *owners=row[@"owners"];if(owners.count!=2)return nil;
    NSDictionary *b=owners[1],*spaces=row[@"spaces"];
    if([row[@"originalBystanders"] count]!=2)return nil;
    for(NSDictionary *peer in row[@"originalBystanders"])if(![peer[@"verified"] isEqual:@YES])return nil;
    if(![b[@"complete"] isEqual:@YES]||![spaces[@"complete"] isEqual:@YES]||
       ![b[@"pid"] isEqual:t[@"pid"]]||![b[@"birth"] isEqual:t[@"birth"]]||![b[@"axWindowsRead"] isEqual:@0])return nil;
    NSMutableSet *numbers=[NSMutableSet set];
    NSArray *controls=b[@"neverOrdered"];
    if(![controls isKindOfClass:NSArray.class]||controls.count!=2||
       ![controls[0][@"kind"] isEqual:@"document"]||![controls[1][@"kind"] isEqual:@"nonactivatingPanel"])return nil;
    for(NSDictionary *c in controls){
        NSNumber *n=c[@"number"];
        if(n.longLongValue<=0||n.unsignedLongLongValue>UINT32_MAX||[n isEqual:t[@"number"]]||
           ![c[@"retainedByFixture"] isEqual:@YES]||![c[@"visible"] isEqual:@NO]||
           ![c[@"key"] isEqual:@NO]||![c[@"main"] isEqual:@NO]||![c[@"miniaturized"] isEqual:@NO])return nil;
        [numbers addObject:n];
    }
    if(numbers.count!=2)return nil;
    NSMutableDictionary *external=[NSMutableDictionary dictionary],*internal=[NSMutableDictionary dictionary];
    for(NSDictionary *surface in b[@"external"][@"surfaces"]){
        NSNumber *n=surface[@"number"];if([n isEqual:t[@"number"]])continue;
        [numbers addObject:n];external[n.stringValue]=surface;
    }
    for(NSDictionary *surface in b[@"fixture"][@"surfaces"]){
        NSNumber *n=surface[@"number"];if(![n isEqual:t[@"number"]])internal[n.stringValue]=surface[@"appKit"];
    }
    NSMutableSet *ax=[NSMutableSet set];
    for(NSDictionary *entry in b[@"axWindows"]){
        if(![entry[@"numberRead"] isEqual:@0]||![entry[@"number"] isKindOfClass:NSNumber.class])return nil;
        [ax addObject:entry[@"number"]];
    }
    NSMutableDictionary *extra=[NSMutableDictionary dictionary];
    for(NSNumber *number in numbers){
        NSString *key=number.stringValue;NSDictionary *where=spaces[@"windows"][key];
        if(!where||![where[@"forward"] isEqual:where[@"reverse"]])return nil;
        extra[key]=@{@"externalCG":external[key]?:NSNull.null,@"internalAppKit":internal[key]?:NSNull.null,
            @"externallyListedAX":[NSNumber numberWithBool:[ax containsObject:number]],@"membership":where};
    }
    return @{@"preloads":controls,@"otherOwnerSurfaces":extra};
}
static NSArray *neverOrderedPair(NSDictionary *t, AXUIElementRef window, YellowNumberReader reader) {
    NSMutableArray *pair=[NSMutableArray array];
    for(int i=0;i<2;i++){
        pump(.13);NSMutableDictionary *row=[documentControlSample(t,window,reader) mutableCopy];row[@"hid"]=applicationHideHIDCounters();
        row[@"naturalFront"]=applicationHideNaturalFront(t,reader);
        NSDictionary *owner=applicationHideOwner(t,window,reader,nil,NO);
        row[@"sourceAXHidden"]=@{@"read":owner[@"ownerAXHiddenRead"],@"value":owner[@"ownerAXHidden"]};
        NSMutableArray *peers=[NSMutableArray array];
        for(NSDictionary *peer in targets)if(peer!=t){
            BOOL parked=[peer[@"hidden"] isEqual:@YES];
            [peers addObject:observe(peer,parked?[peer[@"parking"] unsignedLongLongValue]:home.id,!parked)];
        }
        row[@"originalBystanders"]=peers;[pair addObject:row];
    }
    return pair;
}
static NSDictionary *neverOrderedWindowControl(NSDictionary *t,AXUIElementRef window,YellowNumberReader reader) {
    NSMutableDictionary *r=[@{@"observed":@NO,@"hideAttempts":@0,@"unhideAttempts":@0,
        @"usedForRetirement":@NO,@"productionAdmission":@NO,@"keyEvents":@0} mutableCopy];
    NSArray *inventory=allSpaces(),*hid=applicationHideHIDCounters();
    NSRunningApplication *source=[NSRunningApplication runningApplicationWithProcessIdentifier:[t[@"pid"] intValue]];
    BOOL (^scope)(void)=^BOOL{return ownerMatches(t)&&fixtureConsoleAvailable()&&hid.count>0&&
        [inventory isEqual:allSpaces()]&&[hid isEqual:applicationHideHIDCounters()]&&!source.terminated&&
        [source.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-b"];};
    if(t!=targets[2]||!scope()||source.hidden||frontmostApplication().processIdentifier!=source.processIdentifier||
       ![yellowAtHomeMinimized(t,window,reader)[@"verified"] isEqual:@YES])return r;
    r[@"beforeConstruction"]=neverOrderedPair(t,window,reader);
    r[@"constructAck"]=@(yellowVisibilityCommand(t,@"probeConstructNeverOrdered",yellowNow()+2));
    if(![r[@"constructAck"] isEqual:@YES])return r;
    NSArray *before=neverOrderedPair(t,window,reader);r[@"beforeHide"]=before;
    NSDictionary *opening=neverOrderedProjection(before.firstObject,t);
    BOOL eligible=opening&&[opening isEqual:neverOrderedProjection(before.lastObject,t)]&&scope()&&
        !source.hidden&&frontmostApplication().processIdentifier==source.processIdentifier;
    for(NSDictionary *row in before){
        if(!eligible)break;
        NSDictionary *owner=[row[@"owners"] lastObject],*original=row[@"retainedOriginal"];NSArray *ax=owner[@"axWindows"];
        NSMutableSet *known=[NSMutableSet setWithObject:t[@"number"]];
        for(NSDictionary *preload in owner[@"neverOrdered"])[known addObject:preload[@"number"]];
        NSMutableSet *listed=[NSMutableSet set];
        for(NSDictionary *entry in ax)if([entry[@"number"] isKindOfClass:NSNumber.class])[listed addObject:entry[@"number"]];
        eligible=eligible&&[owner[@"documents"] isEqual:@[t[@"number"]]]&&listed.count==ax.count&&
            [listed containsObject:t[@"number"]]&&[listed isSubsetOfSet:known]&&
            [original[@"originalIdentity"] isEqual:@YES]&&[original[@"frameMatches"] isEqual:@YES]&&[original[@"minimized"] isEqual:@YES]&&
            [row[@"primaryAXRoot"][@"AXFocusedWindow"][@"read"] isEqual:@(kAXErrorNoValue)];
    }
    r[@"preloadScopeConfirmed"]=@(eligible);
    if(eligible){
        r[@"hideAttempts"]=@1;r[@"externalHideBool"]=@([source hide]);
        NSArray *hidden=neverOrderedPair(t,window,reader);r[@"firstAfterHide"]=hidden;
        BOOL incompleteInternal=NO,externalComplete=YES;
        for(NSDictionary *sample in hidden){
            NSDictionary *owner=[sample[@"owners"] lastObject];
            incompleteInternal|=[owner[@"fixture"] isKindOfClass:NSDictionary.class]&&[owner[@"fixture"][@"complete"] isEqual:@NO];
            externalComplete=externalComplete&&[owner[@"external"][@"complete"] isEqual:@YES]&&
                [owner[@"workerAttachments"][@"status"] isEqual:@1]&&[sample[@"spaces"][@"complete"] isEqual:@YES]&&
                [owner[@"fixtureBound"] isEqual:@YES]&&[sample[@"sourceAXHidden"][@"value"] isEqual:@YES];
        }
        if(incompleteInternal&&externalComplete&&scope())hidden=neverOrderedPair(t,window,reader);
        r[@"afterHide"]=hidden;
        BOOL hiddenConfirmed=scope();
        for(NSDictionary *row in hidden)hiddenConfirmed=hiddenConfirmed&&[row[@"sourceAXHidden"][@"value"] isEqual:@YES]&&[[row[@"owners"] lastObject][@"ownerHidden"] isEqual:@YES]&&
            [row[@"retainedOriginal"][@"originalIdentity"] isEqual:@YES]&&[row[@"retainedOriginal"][@"frameMatches"] isEqual:@YES]&&
            [row[@"retainedOriginal"][@"minimized"] isEqual:@YES];
        r[@"hideConfirmed"]=@(hiddenConfirmed);
        if(hiddenConfirmed){r[@"unhideAttempts"]=@1;r[@"externalUnhideBool"]=@([source unhide]);}
        // Observe the external operation before any owner fallback. A cached
        // NSRunningApplication.hidden flag alone cannot identify an outstanding hide.
        NSArray *after=neverOrderedPair(t,window,reader);r[@"afterExternalUnhide"]=after;
        BOOL unhidden=scope()&&[r[@"unhideAttempts"] isEqual:@1];
        for(NSDictionary *row in after)
            unhidden=unhidden&&[[row[@"owners"] lastObject][@"ownerHidden"] isEqual:@NO]&&
                [row[@"sourceAXHidden"][@"read"] isEqual:@0]&&[row[@"sourceAXHidden"][@"value"] isEqual:@NO];
        r[@"externalUnhideConfirmed"]=@(unhidden);
        if(!unhidden&&scope()&&[[after.lastObject[@"owners"] lastObject][@"ownerHidden"] isEqual:@YES]){
            r[@"fixtureCleanupUnhideAck"]=@(yellowVisibilityCommand(t,@"probeUnhideWithoutActivation",yellowNow()+2));
            r[@"afterFixtureCleanup"]=neverOrderedPair(t,window,reader);
        }
        BOOL restored=hiddenConfirmed&&unhidden;
        for(NSDictionary *row in after)restored=restored&&[[row[@"owners"] lastObject][@"ownerHidden"] isEqual:@NO]&&
            [row[@"retainedOriginal"][@"minimized"] isEqual:@YES]&&[row[@"retainedOriginal"][@"originalIdentity"] isEqual:@YES]&&
            [row[@"retainedOriginal"][@"frameMatches"] isEqual:@YES]&&[opening isEqual:neverOrderedProjection(row,t)];
        r[@"allNontargetSurfacesRestored"]=@(restored);
        BOOL preserved=restored;
        for(NSDictionary *row in hidden)preserved=preserved&&[opening isEqual:neverOrderedProjection(row,t)];
        r[@"allNontargetSurfacesPreservedDuringAndAfter"]=@(preserved);
        r[@"observed"]=[NSNumber numberWithBool:hiddenConfirmed&&unhidden];
    }
    if(ownerMatches(t)&&fixtureConsoleAvailable())r[@"closeAck"]=@(yellowVisibilityCommand(t,@"probeCloseNeverOrdered",yellowNow()+2));
    NSArray *afterClose=neverOrderedPair(t,window,reader);r[@"afterClose"]=afterClose;
    BOOL closed=opening&&[r[@"closeAck"] isEqual:@YES]&&scope();
    for(NSDictionary *row in afterClose){
        NSDictionary *owner=[row[@"owners"] lastObject];
        closed=closed&&[owner[@"complete"] isEqual:@YES]&&[owner[@"neverOrdered"] isEqual:@[]];
        for(NSDictionary *control in opening[@"preloads"]){
            NSNumber *n=control[@"number"];
            closed=closed&&![[owner[@"external"][@"surfaces"] valueForKey:@"number"] containsObject:n]&&
                ![[owner[@"axWindows"] valueForKey:@"number"] containsObject:n];
        }
    }
    r[@"controlsRemovedFromFixtureCGAndAX"]=@(closed);
    return r;
}
