#import "split-owner-state.h"

// Isolated system control. Use the same signed-fixture admission and native
// menu/picker operations as the product harness, without constructing a Host.
static NSDictionary *nativePickerInput(NSString *operation, NSDictionary *first, NSDictionary *second) {
    NSString *stem=[outDirectory stringByAppendingPathComponent:[@"native-split-" stringByAppendingString:operation]];
    NSDictionary *request=@{@"operation":operation,@"nonce":runNonce,@"home":@(home.id),@"fixturePID":first[@"pid"],
        @"fixtureBirth":first[@"birth"],@"fixtureExecutable":first[@"executable"],@"numbers":@[first[@"number"],second[@"number"]]};
    NSString *input=[stem stringByAppendingString:@".request.json"],*output=[stem stringByAppendingString:@".result.json"];
    NSString *log=[stem stringByAppendingString:@".stderr.log"];
    if(![[NSJSONSerialization dataWithJSONObject:request options:0 error:NULL] writeToFile:input atomically:YES])return @{};
    for(NSString *path in @[output,log]){
        if([NSFileManager.defaultManager fileExistsAtPath:path]||![NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil])return @{};
    }
    NSTask *task=[NSTask new];task.executableURL=[NSURL fileURLWithPath:[outDirectory stringByAppendingPathComponent:@"kit/SplitViewHelper"]];
    task.standardInput=[NSFileHandle fileHandleForReadingAtPath:input];task.standardOutput=[NSFileHandle fileHandleForWritingAtPath:output];
    task.standardError=[NSFileHandle fileHandleForWritingAtPath:log];
    NSError *error=nil;if(![task launchAndReturnError:&error])return @{@"launchError":@(error.code)};
    double until=NSProcessInfo.processInfo.systemUptime+12;
    while(task.running&&NSProcessInfo.processInfo.systemUptime<until)pump(.05);
    if(task.running){
        [task terminate];
        double deadline=NSProcessInfo.processInfo.systemUptime+1;
        while(task.running&&NSProcessInfo.processInfo.systemUptime<deadline)pump(.05);
        return @{@"reason":@"helperTimedOut",@"childExited":@(!task.running)};
    }
    return task.terminationStatus==0?(readJSON(output)?:@{}):@{@"exit":@(task.terminationStatus)};
}

static uint64_t originalNativeSplitSpace(NSDictionary *target, NSArray *original) {
    uint32_t number=[target[@"number"] unsignedIntValue];uint64_t spaces[128],occupants[8192];
    int count=np_stage_membership(connection,number,spaces,128);
    if(!ownerMatches(target)||count!=1||[original containsObject:@(spaces[0])])return 0;
    NPStageDesktop desktops[512];int n=np_stage_desktops(connection,desktops,512),matches=0;
    if(n<1||n>512)return 0;
    for(int i=0;i<n;i++)if(desktops[i].id==spaces[0]&&desktops[i].kind==4&&!memcmp(desktops[i].display,home.display,16))matches++;
    int members=np_stage_occupants(connection,spaces[0],occupants,8192),receiver=0;
    if(members<=0||members>8192)return 0;
    for(int i=0;i<members;i++)if(occupants[i]==number)receiver++;
    return matches==1&&receiver==1?spaces[0]:0;
}

static NSDictionary *nativePairSample(NSDictionary *first, NSDictionary *second, NSArray *original) {
    NPStageWindow a={0},b={0};uint64_t space=originalNativeSplitSpace(first,original);
    BOOL same=space!=0&&originalNativeSplitSpace(second,original)==space;
    NPStageDesktop catalog[512];int count=np_stage_desktops(connection,catalog,512),current=0;uint64_t active=0;
    if(count>0&&count<=512)for(int i=0;i<count;i++)if(catalog[i].current){current++;active=catalog[i].id;}
    BOOL drawn=same&&current==1&&active==space&&np_stage_window([first[@"number"] unsignedIntValue],&a)==1&&np_stage_window([second[@"number"] unsignedIntValue],&b)==1&&
        a.pid==[first[@"pid"] intValue]&&a.birth==[first[@"birth"] unsignedLongLongValue]&&b.pid==a.pid&&b.birth==a.birth&&
        a.layer_zero&&b.layer_zero&&a.onboard&&b.onboard;
    CGRect screen=CGDisplayBounds(CGMainDisplayID());
    BOOL halves=drawn&&fabs(a.rect[0]+a.rect[2]-b.rect[0])<30&&fabs(a.rect[3]-b.rect[3])<40&&
        fmin(a.rect[3],b.rect[3])>screen.size.height*.8&&b.rect[0]+b.rect[2]-a.rect[0]>screen.size.width*.9;
    return @{@"uptime":@(NSProcessInfo.processInfo.systemUptime),@"space":@(space),@"same":@(same),@"current":@(active),@"currentCount":@(current),@"verified":@(halves),
        @"numbers":@[first[@"number"],second[@"number"]],@"frames":@[@[@(a.rect[0]),@(a.rect[1]),@(a.rect[2]),@(a.rect[3])],
                                                                    @[@(b.rect[0]),@(b.rect[1]),@(b.rect[2]),@(b.rect[3])]]};
}

static NSDictionary *splitMemberState(NSDictionary *target,NSArray *pair) {
    NSDictionary *state=readJSON([target[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    return splitOwnerState(state,pair,target,runNonce,NSProcessInfo.processInfo.systemUptime,ownerMatches(target));
}

static NSDictionary *splitPhysicalSample(NSDictionary *target,NSArray *pair,NSArray *original,BOOL extras) {
    NSMutableDictionary *sample=[rapidNativeSample(target,original,extras) mutableCopy];
    NSDictionary *member=splitMemberState(target,pair);
    sample[@"ownerState"]=member;sample[@"ownerFullscreen"]=member[@"fullScreen"]?:NSNull.null;
    return sample;
}

static NSDictionary *observeNativeSplit(NSArray *enrolled, NSArray *original) {
    NSMutableDictionary *proof=[@{@"nonce":runNonce,@"originalInventory":original?:@[],@"home":@(home.id),@"observed":@NO} mutableCopy];
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    proof[@"reason"]=@"isolatedHostedFixtureOrConsoleUnavailable";
    if(![env[@"GITHUB_ACTIONS"] isEqual:@"true"]||![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]||
       ![env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"]||!fixtureConsoleAvailable()||engine||writeCount||
       enrolled.count!=3||!original.count)return proof;
    NSDictionary *a=enrolled[0],*b=enrolled[1];NSArray *pair=@[a,b];
    NSDictionary *source=splitMemberState(a,pair),*sibling=splitMemberState(b,pair);
    proof[@"sourceBeforeMenu"]=source;proof[@"siblingBeforeMenu"]=sibling;
    if(![source[@"fullScreen"] isEqual:@NO]||![sibling[@"fullScreen"] isEqual:@NO]){
        proof[@"reason"]=@"originalPairOrdinaryFlagsUnconfirmed";return proof;
    }
    if(!prepareFixtureFocus(a,@"beforeNativeSplitMenu")){proof[@"reason"]=@"sourceFocusUnconfirmed";return proof;}
    proof[@"reason"]=@"systemTileInputUnconfirmed";
    NSDictionary *tile=nativePickerInput(@"tile",a,b);proof[@"tile"]=tile;
    if(![tile[@"issued"] isEqual:@YES]||![tile[@"axError"] isEqual:@0])return proof;
    uint64_t half=0;double until=NSProcessInfo.processInfo.systemUptime+5;
    do { half=originalNativeSplitSpace(a,original);if(half)break;pump(.1); } while(NSProcessInfo.processInfo.systemUptime<until);
    proof[@"reason"]=half?@"pairOrReturnUnconfirmed":@"nativeHalfSpaceUnconfirmed";
    proof[@"halfSpace"]=@(half);proof[@"sourceAfterMenu"]=splitPhysicalSample(a,pair,original,YES);
    proof[@"targetAfterMenu"]=splitPhysicalSample(b,pair,original,NO);
    NSMutableArray *matching=[NSMutableArray array];BOOL paired=NO;
    if(half){
        NSDictionary *pair=nativePickerInput(@"pair",a,b);proof[@"pair"]=pair;
        if([pair[@"alreadyTogether"] isEqual:@YES]||([pair[@"issued"] isEqual:@YES]&&(!pair[@"axError"]||[pair[@"axError"] isEqual:@0]))){
            until=NSProcessInfo.processInfo.systemUptime+6;
            do {
                NSDictionary *sample=nativePairSample(a,b,original);
                if([sample[@"verified"] isEqual:@YES]&&[sample[@"space"] unsignedLongLongValue]==half)[matching addObject:sample];
                else [matching removeAllObjects];
                if(matching.count==2){paired=YES;break;}pump(.1);
            } while(NSProcessInfo.processInfo.systemUptime<until);
        }
        if(!paired&&originalNativeSplitSpace(a,original)==half)
            proof[@"cancel"]=nativePickerInput(@"cancelPicker",a,b);
    }
    proof[@"pairReadbacks"]=matching;
    NSMutableArray *exitRequests=[NSMutableArray array];
    for(NSDictionary *t in @[a,b])if(half&&originalNativeSplitSpace(t,original)==half&&[splitMemberState(t,pair)[@"fullScreen"] isEqual:@YES]){
        BOOL issued=ownerCommand(t,@"fullscreen");
        [exitRequests addObject:@{@"number":t[@"number"],@"acknowledged":@(issued)}];
        if(issued)(void)waitOwnerState(t,@"fullScreen",NO);
    }
    proof[@"exitRequests"]=exitRequests;proof[@"sourceAfterExit"]=splitPhysicalSample(a,pair,original,YES);
    if(paired)proof[@"reason"]=@"nativePairObserved";
    proof[@"observed"]=@(paired);return proof;
}
