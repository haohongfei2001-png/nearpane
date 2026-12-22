// No Host or engine handle exists in this control. Only the original disposable
// FixtureB document is asked to enter and leave native AppKit fullscreen.
static id rapidNumbers(const uint64_t *ids,int count) {
    if(count<0)return NSNull.null;
    NSMutableArray *rows=[NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for(int i=0;i<count;i++)[rows addObject:@(ids[i])];
    return rows;
}
static NSNumber *rapidOwnerFullscreen(NSDictionary *target) {
    NSDictionary *s=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    NSArray *windows=s[@"windows"];NSDictionary *w=windows.count==1?windows.firstObject:nil;
    id flag=w[@"fullScreen"];double age=NSProcessInfo.processInfo.systemUptime-[s[@"uptime"] doubleValue];
    return ownerMatches(target)&&[s[@"nonce"] isEqual:runNonce]&&[s[@"birth"] isEqual:target[@"birth"]]&&
        [s[@"pid"] isEqual:target[@"pid"]]&&[s[@"bundle"] isEqual:@"com.holdsnow.stage-engine-fixture-b"]&&
        [w[@"index"] isEqual:target[@"index"]]&&[w[@"number"] isEqual:target[@"number"]]&&age>=0&&age<1&&
        flag&&CFGetTypeID((__bridge CFTypeRef)flag)==CFBooleanGetTypeID()?flag:nil;
}
static uint64_t rapidProcessBirth(pid_t pid) {
    struct proc_bsdinfo info={0};
    return pid>1&&proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info))==sizeof(info)&&
        info.pbi_pid==(uint32_t)pid&&info.pbi_start_tvsec>0&&info.pbi_start_tvusec<1000000
        ?info.pbi_start_tvsec*1000000+info.pbi_start_tvusec:0;
}
static NSDictionary *rapidOccupantOwner(NSNumber *number,NSArray *enrolled) {
    NSMutableDictionary *row=[@{@"number":number,@"classification":@"unknown"} mutableCopy];
    if(number.unsignedLongLongValue>UINT32_MAX)return row;
    const void *raw=(const void *)(uintptr_t)number.unsignedIntValue;
    CFArrayRef ids=CFArrayCreate(NULL,&raw,1,NULL);
    NSArray *descriptions=ids?CFBridgingRelease(CGWindowListCreateDescriptionFromArray(ids)):nil;
    if(ids)CFRelease(ids);
    row[@"descriptionCount"]=descriptions?@(descriptions.count):NSNull.null;
    NSDictionary *d=descriptions.count==1?descriptions.firstObject:nil;
    if(![d[(id)kCGWindowNumber] isEqual:number])return row;
    NSNumber *p=d[(id)kCGWindowOwnerPID];pid_t pid=p.intValue;
    if(![p isKindOfClass:NSNumber.class]||pid<=1)return row;
    uint64_t started=rapidProcessBirth(pid);
    row[@"pid"]=p;row[@"openingBirth"]=@(started);row[@"layer"]=d[(id)kCGWindowLayer]?:NSNull.null;
    row[@"descriptionOnscreen"]=d[(id)kCGWindowIsOnscreen]?:NSNull.null;
    SecCodeRef code=NULL;SecRequirementRef requirement=NULL;CFDictionaryRef info=NULL;
    OSStatus guest=SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)@{(__bridge id)kSecGuestAttributePid:p},kSecCSDefaultFlags,&code);
    OSStatus req=SecRequirementCreateWithString(CFSTR("anchor apple"),kSecCSDefaultFlags,&requirement);
    OSStatus valid=guest==errSecSuccess&&req==errSecSuccess?SecCodeCheckValidity(code,kSecCSStrictValidate,requirement):errSecParam;
    OSStatus identity=guest==errSecSuccess?SecCodeCopySigningInformation(code,kSecCSSigningInformation,&info):guest;
    NSDictionary *signing=CFBridgingRelease(info);
    id identifier=signing[(__bridge id)kSecCodeInfoIdentifier];uint64_t closing=rapidProcessBirth(pid);
    row[@"closingBirth"]=@(closing);row[@"appleAnchorResult"]=@(valid);row[@"signingInfoResult"]=@(identity);
    row[@"signingID"]=identifier?:NSNull.null;
    if(started&&started==closing){
        if(valid==errSecSuccess&&identity==errSecSuccess&&[identifier isKindOfClass:NSString.class])
            row[@"classification"]=@"appleSignedOccupant";
        for(NSDictionary *t in enrolled)if([t[@"pid"] isEqual:p]&&[t[@"birth"] unsignedLongLongValue]==started&&ownerMatches(t)){
            row[@"classification"]=@"otherFixtureSurface";
            if([t[@"number"] isEqual:number]){row[@"classification"]=@"enrolledWindow";break;}
        }
    }
    if(requirement)CFRelease(requirement);if(code)CFRelease(code);
    return row;
}
static NSDictionary *rapidNativeSample(NSDictionary *target,NSArray *original,BOOL identifyExtras) {
    double start=NSProcessInfo.processInfo.systemUptime;uint64_t ids[2048],forward[128],reverse[8192];
    NPStageDesktop desktops[512],current={0};int n=np_stage_desktops(connection,desktops,512),found=0;
    for(int i=0;i<n;i++)if(desktops[i].current){current=desktops[i];found++;}
    int total=np_stage_all_spaces(connection,ids,2048);
    NSArray *global=total>=0?rapidNumbers(ids,total):nil;
    uint32_t number=[target[@"number"] unsignedIntValue];
    int membership=np_stage_membership(connection,number,forward,128);
    int occupants=found==1?np_stage_occupants(connection,current.id,reverse,8192):-1;
    NPStageWindow window={0};int cg=np_stage_window(number,&window);
    NSNumber *flag=rapidOwnerFullscreen(target);
    NSMutableDictionary *sample=[@{@"start":@(start),@"ownerFullscreen":flag?:NSNull.null,
        @"currentCount":@(found),@"managedRead":@(n),@"current":found==1?@(current.id):NSNull.null,
        @"currentType":found==1?@(current.kind):NSNull.null,
        @"currentUUID":found==1?[[NSUUID alloc] initWithUUIDBytes:current.uuid].UUIDString:NSNull.null,
        @"global":global?:NSNull.null,@"windowForward":rapidNumbers(forward,membership),
        @"currentReverse":rapidNumbers(reverse,occupants),@"windowCGRead":@(cg),
        @"cgPID":cg==1?@(window.pid):NSNull.null,@"cgBirth":cg==1?@(window.birth):NSNull.null,
        @"cgVisible":cg==1?@(window.onboard):NSNull.null} mutableCopy];
    if(identifyExtras&&global){
        NSMutableDictionary *extras=[NSMutableDictionary dictionary];
        for(NSNumber *sid in global){
            if([original containsObject:sid]||extras[sid.stringValue]||extras.count>=16)continue;
            int kind=-1;int typed=np_stage_space_type(connection,sid.unsignedLongLongValue,&kind);
            int members=np_stage_occupants(connection,sid.unsignedLongLongValue,reverse,8192);
            id opening=rapidNumbers(reverse,members);NSMutableArray *owners=[NSMutableArray array];
            if(members>=0&&members<=64)for(NSNumber *number in opening)[owners addObject:rapidOccupantOwner(number,targets)];
            int closing=np_stage_occupants(connection,sid.unsignedLongLongValue,reverse,8192);
            extras[sid.stringValue]=@{@"type":typed==1?@(kind):NSNull.null,@"openingOccupants":opening,
                @"owners":owners,@"closingOccupants":rapidNumbers(reverse,closing)};
        }
        sample[@"extraSpaces"]=extras;
        int closed=np_stage_all_spaces(connection,ids,2048);sample[@"closingGlobal"]=rapidNumbers(ids,closed);
    }
    sample[@"end"]=@(NSProcessInfo.processInfo.systemUptime);return sample;
}
static NSDictionary *rapidNativeFullscreen(NSDictionary *target,NSArray *original) {
    NSMutableDictionary *proof=[@{@"nonce":runNonce,@"pid":target[@"pid"],@"birth":target[@"birth"],@"window":target[@"number"],
        @"home":@(home.id),@"originalInventory":original,@"observed":@NO,@"entryRequests":@0,@"exitRequests":@0} mutableCopy];
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    BOOL hosted=[env[@"GITHUB_ACTIONS"] isEqual:@"true"]&&[env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]&&
        [env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"];
    BOOL console=fixtureConsoleAvailable();
    NSNumber *initialFull=rapidOwnerFullscreen(target);
    proof[@"preflight"]=@{@"hosted":@(hosted),@"ordinaryConsole":@(console),
        @"engineAbsent":[NSNumber numberWithBool:!engine&&!writeCount],@"originalOwnerFullscreen":initialFull?:NSNull.null};
    if(!hosted||engine||writeCount||!console||![initialFull isEqual:@NO])return proof;
    BOOL exactFocus=prepareFixtureFocus(target,@"beforeNativeOnlyFullscreen");proof[@"exactStartingFocus"]=@(exactFocus);
    if(!exactFocus)return proof;
    proof[@"before"]=rapidNativeSample(target,original,YES);
    if(![rapidOwnerFullscreen(target) isEqual:@NO]||![observe(target,home.id,YES)[@"verified"] boolValue]||
       ![foregroundFocusSample(target)[@"verified"] boolValue])return proof;
    proof[@"entryRequests"]=@1;BOOL ack=ownerCommand(target,@"fullscreen");proof[@"entryAcknowledged"]=@(ack);
    NSMutableArray *samples=[NSMutableArray array];double until=NSProcessInfo.processInfo.systemUptime+6;
    unsigned consecutive=0;BOOL witnessed=NO;NSNumber *previous=nil;
    do{
        NSDictionary *s=rapidNativeSample(target,original,NO);[samples addObject:s];
        id current=s[@"current"],reverse=s[@"currentReverse"],forward=s[@"windowForward"];
        BOOL full=[s[@"ownerFullscreen"] isEqual:@YES]&&[s[@"currentType"] isEqual:@4]&&![current isEqual:@(home.id)]&&
            [s[@"cgPID"] isEqual:target[@"pid"]]&&[s[@"cgBirth"] isEqual:target[@"birth"]]&&[s[@"cgVisible"] isEqual:@1]&&
            [forward isKindOfClass:NSArray.class]&&[forward containsObject:current]&&
            [reverse isKindOfClass:NSArray.class]&&[reverse containsObject:target[@"number"]];
        consecutive=full?([previous isEqual:current]?consecutive+1:1):0;previous=full?current:nil;
        witnessed=witnessed||consecutive>=2;pump(.15);
    }while(NSProcessInfo.processInfo.systemUptime<until);
    proof[@"entrySamples"]=samples;proof[@"nativeFullscreenSeenTwice"]=@(witnessed);
    proof[@"beforeExit"]=rapidNativeSample(target,original,YES);
    if(![rapidOwnerFullscreen(target) isEqual:@YES])return proof;
    proof[@"exitRequests"]=@1;BOOL exitAck=ownerCommand(target,@"fullscreen");proof[@"exitAcknowledged"]=@(exitAck);
    BOOL homeAgain=exitAck;for(NSDictionary *t in targets)homeAgain=verify(t,home.id,YES,@"nativeOnlyReturn")&&homeAgain;
    NSDictionary *after=rapidNativeSample(target,original,YES);proof[@"afterExit"]=after;
    proof[@"windowsReturned"]=@(homeAgain);proof[@"observed"]=[NSNumber numberWithBool:ack&&witnessed&&homeAgain&&
        [after[@"current"] isEqual:@(home.id)]&&[after[@"currentType"] isEqual:@0]&&[after[@"ownerFullscreen"] isEqual:@NO]];
    return proof;
}
