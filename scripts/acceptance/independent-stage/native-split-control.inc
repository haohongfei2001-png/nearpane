#import "split-owner-state.h"
#import "split-native-visit.h"
#import "../../../Sources/CReadOnlySpaces/include/NativeSplitReceiver.h"

// Isolated system control. Use the same signed-fixture admission and native
// menu/picker operations as the product harness, without constructing a Host.
static NSDictionary *nativePickerOperation(NSString *operation, NSDictionary *first, NSDictionary *second, NSArray *original,
                                           uint64_t native,NSArray *inputCounts,NSString *receiptDirectory) {
    NSString *stem=[receiptDirectory stringByAppendingPathComponent:[@"native-split-" stringByAppendingString:operation]];
    NSMutableDictionary *request=[@{@"operation":operation,@"nonce":runNonce,@"originalSpaces":original,@"home":@(home.id),@"fixturePID":first[@"pid"],
        @"fixtureBirth":first[@"birth"],@"fixtureExecutable":first[@"executable"],@"numbers":@[first[@"number"],second[@"number"]]} mutableCopy];
    if(native&&inputCounts){request[@"nativeSpace"]=@(native);request[@"originalInput"]=inputCounts;}
    NSString *input=[stem stringByAppendingString:@".request.json"],*output=[stem stringByAppendingString:@".result.json"];
    NSString *log=[stem stringByAppendingString:@".stderr.log"];
    if(![[NSJSONSerialization dataWithJSONObject:request options:0 error:NULL] writeToFile:input atomically:YES])return @{};
    for(NSString *path in @[output,log]){
        if([NSFileManager.defaultManager fileExistsAtPath:path]||![NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil])return @{};
    }
    NSURL *kit=[receiptDirectory isEqual:outDirectory]?[NSURL fileURLWithPath:[outDirectory stringByAppendingPathComponent:@"kit"]]:
        NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    NSTask *task=[NSTask new];task.executableURL=[kit URLByAppendingPathComponent:@"SplitViewHelper"];
    task.standardInput=[NSFileHandle fileHandleForReadingAtPath:input];task.standardOutput=[NSFileHandle fileHandleForWritingAtPath:output];
    task.standardError=[NSFileHandle fileHandleForWritingAtPath:log];
    NSError *error=nil;if(![task launchAndReturnError:&error])return @{@"launchError":@(error.code)};
    pid_t child=task.processIdentifier;BOOL series=![receiptDirectory isEqual:outDirectory];
    uint64_t childBirth=series?birth(child):0;
    double until=NSProcessInfo.processInfo.systemUptime+12;
    while(task.running&&NSProcessInfo.processInfo.systemUptime<until)pump(.05);
    if(task.running){
        [task terminate];
        double deadline=NSProcessInfo.processInfo.systemUptime+1;
        while(task.running&&NSProcessInfo.processInfo.systemUptime<deadline)pump(.05);
        if(!series)return @{@"reason":@"helperTimedOut",@"childExited":@(!task.running)};
        if(task.running&&childBirth&&task.processIdentifier==child&&birth(child)==childBirth){
            kill(child,SIGKILL);deadline=NSProcessInfo.processInfo.systemUptime+1;
            while(task.running&&NSProcessInfo.processInfo.systemUptime<deadline)pump(.05);
        }
        BOOL stopped=!task.running;
        return @{@"reason":@"helperTimedOut",@"helperProcess":@{@"pid":@(child),@"birth":@(childBirth),
            @"terminated":@(stopped),@"exit":stopped?@(task.terminationStatus):NSNull.null}};
    }
    if(!series)return task.terminationStatus==0?(readJSON(output)?:@{}):@{@"exit":@(task.terminationStatus)};
    NSMutableDictionary *result=task.terminationStatus==0?[(readJSON(output)?:@{}) mutableCopy]:[NSMutableDictionary dictionary];
    result[@"helperProcess"]=@{@"pid":@(child),@"birth":@(childBirth),@"terminated":[NSNumber numberWithBool:!task.running],@"exit":@(task.terminationStatus)};
    if(task.terminationStatus!=0)result[@"exit"]=@(task.terminationStatus);
    return result;
}

static NSDictionary *nativePickerInput(NSString *operation,NSDictionary *first,NSDictionary *second,NSArray *original,NSString *receiptDirectory) {
    return nativePickerOperation(operation,first,second,original,0,nil,receiptDirectory);
}

static id splitAX(NSDictionary *target) {
    id app=CFBridgingRelease(AXUIElementCreateApplication([target[@"pid"] intValue]));
    if(!app||AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app,.12)!=kAXErrorSuccess)return nil;
    return CFBridgingRelease(copyFixtureAXWindow((__bridge AXUIElementRef)app,target));
}

static uint64_t splitMemberSpace(NSDictionary *target, NSArray *original, id originalAX, BOOL source, BOOL visible, BOOL retainedSibling) {
    uint32_t number=[target[@"number"] unsignedIntValue];uint64_t spaces[128],occupants[8192],closing[128];
    int count=np_stage_membership(connection,number,spaces,128);
    id receiver=visible?splitAX(target):nil;
    BOOL bound=visible?(originalAX&&receiver&&CFEqual((__bridge CFTypeRef)originalAX,(__bridge CFTypeRef)receiver)):(!source&&retainedSibling);
    NPStageWindow cg={0};
    if(!ownerMatches(target)||!bound||
       count<1||count>(source?2:1)||np_stage_window(number,&cg)!=1||cg.onboard!=(uint32_t)visible||!cg.layer_zero||
       cg.pid!=[target[@"pid"] intValue]||cg.birth!=[target[@"birth"] unsignedLongLongValue])return 0;
    NPStageDesktop desktops[512];int n=np_stage_desktops(connection,desktops,512);
    if(n<1||n>512)return 0;
    int homeMembers=np_stage_occupants(connection,home.id,occupants,8192);
    if(homeMembers<0||homeMembers>8192)return 0;
    for(int i=0;i<homeMembers;i++)if(occupants[i]==number)return 0;
    uint64_t split=0,companion=0;
    for(int index=0;index<count;index++){
        uint64_t space=spaces[index];int kind=-1;
        if(!space||[original containsObject:@(space)]||np_stage_space_type(connection,space,&kind)!=1)return 0;
        int managed=0,matches=0;
        for(int i=0;i<n;i++)if(desktops[i].id==space){
            managed++;
            if(desktops[i].kind==4&&!memcmp(desktops[i].display,home.display,16))matches++;
        }
        int members=np_stage_occupants(connection,space,occupants,8192),occurrences=0;
        if(members<1||members>8192)return 0;
        for(int i=0;i<members;i++)if(occupants[i]==number)occurrences++;
        if(occurrences!=1)return 0;
        if(kind==4&&!split&&managed==1&&matches==1)split=space;
        else if(source&&kind==3&&!companion&&managed==0&&members==1)companion=space;
        else return 0;
    }
    return np_stage_membership(connection,number,closing,128)==count&&!memcmp(spaces,closing,(size_t)count*sizeof(*spaces))?split:0;
}

static uint64_t originalNativeSplitSpace(NSDictionary *target,NSArray *original,id ax,BOOL source) {
    return splitMemberSpace(target,original,ax,source,YES,NO);
}

static NSDictionary *nativePairSample(NSDictionary *first, NSDictionary *second, NSArray *original, id aAX, id bAX) {
    NPStageWindow a={0},b={0};uint64_t space=originalNativeSplitSpace(first,original,aAX,YES);
    BOOL same=space!=0&&originalNativeSplitSpace(second,original,bAX,NO)==space;
    NPStageDesktop catalog[512];int count=np_stage_desktops(connection,catalog,512),current=0;uint64_t active=0;
    if(count>0&&count<=512)for(int i=0;i<count;i++)if(catalog[i].current){current++;active=catalog[i].id;}
    BOOL drawn=same&&current==1&&active==space&&np_stage_window([first[@"number"] unsignedIntValue],&a)==1&&np_stage_window([second[@"number"] unsignedIntValue],&b)==1&&
        a.pid==[first[@"pid"] intValue]&&a.birth==[first[@"birth"] unsignedLongLongValue]&&b.pid==a.pid&&b.birth==a.birth&&
        a.layer_zero&&b.layer_zero&&a.onboard&&b.onboard;
    CGRect screen=CGDisplayBounds(CGMainDisplayID());
    BOOL halves=drawn&&fabs(a.rect[0]+a.rect[2]-b.rect[0])<30&&fabs(a.rect[3]-b.rect[3])<40&&
        fmin(a.rect[3],b.rect[3])>screen.size.height*.8&&b.rect[0]+b.rect[2]-a.rect[0]>screen.size.width*.9;
    return @{@"uptime":@(NSProcessInfo.processInfo.systemUptime),@"space":@(space),@"same":@(same),@"current":@(active),@"currentCount":@(current),@"verified":@(halves),
        @"screen":@[@(screen.origin.x),@(screen.origin.y),@(screen.size.width),@(screen.size.height)],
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

// A picker Escape and an AppKit fullscreen toggle are independent writes. Sample
// original identity and placement before deciding whether another write is due.
static NSDictionary *waitSplitReturn(NSDictionary *target,NSArray *pair,NSArray *original,id originalAX) {
    NSMutableArray *positives=[NSMutableArray array];NSDictionary *last=nil;
    double end=NSProcessInfo.processInfo.systemUptime+3;
    do {
        NSDictionary *state=splitPhysicalSample(target,pair,original,NO),*window=observe(target,home.id,YES);
        id ax=splitAX(target);
        BOOL sameAX=ax&&CFEqual((__bridge CFTypeRef)ax,(__bridge CFTypeRef)originalAX);
        BOOL ordinary=[state[@"currentCount"] isEqual:@1]&&[state[@"currentType"] isEqual:@0]&&
            [state[@"current"] isEqual:@(home.id)]&&[state[@"currentUUID"] isEqual:[[NSUUID alloc] initWithUUIDBytes:home.uuid].UUIDString];
        BOOL returned=sameAX&&ordinary&&[state[@"ownerFullscreen"] isEqual:@NO]&&[window[@"verified"] isEqual:@YES];
        last=@{@"observed":state,@"window":window,@"sameOriginalAX":@(sameAX),@"originalHomeCurrent":@(ordinary)};
        if(returned)[positives addObject:last];else [positives removeAllObjects];
        if(positives.count==2)break;
        pump(.06);
    } while(NSProcessInfo.processInfo.systemUptime<end);
    return @{@"returned":[NSNumber numberWithBool:positives.count==2],@"readbacks":positives,@"last":last};
}

// Leaving the first pane can present its original home while the other
// original pane remains a fullscreen window on the previously observed Space.
static NSDictionary *remainingSplitSibling(NSDictionary *source,NSDictionary *sibling,NSArray *pair,NSArray *original,
                                            id aAX,id bAX,uint64_t half) {
    NSDictionary *state=splitPhysicalSample(sibling,pair,original,YES),*sourceHome=observe(source,home.id,YES);
    id originalSource=splitAX(source);
    BOOL sameSource=originalSource&&CFEqual((__bridge CFTypeRef)originalSource,(__bridge CFTypeRef)aAX);
    NPStageWindow cg={0};CGRect screen=CGDisplayBounds(CGMainDisplayID());
    BOOL fullscreenFrame=np_stage_window([sibling[@"number"] unsignedIntValue],&cg)==1&&cg.layer_zero&&!cg.onboard&&
        cg.pid==[sibling[@"pid"] intValue]&&cg.birth==[sibling[@"birth"] unsignedLongLongValue]&&
        fabs(cg.rect[0]-screen.origin.x)<=2&&fabs(cg.rect[1]-screen.origin.y)<=2&&
        fabs(cg.rect[2]-screen.size.width)<=2&&fabs(cg.rect[3]-screen.size.height)<=2;
    CFTypeRef flag=NULL,minimized=NULL;
    AXError fullRead=AXUIElementCopyAttributeValue((__bridge AXUIElementRef)bAX,CFSTR("AXFullScreen"),&flag);
    AXError minRead=AXUIElementCopyAttributeValue((__bridge AXUIElementRef)bAX,kAXMinimizedAttribute,&minimized);
    BOOL full=fullRead==kAXErrorSuccess&&flag&&CFEqual(flag,kCFBooleanTrue);
    BOOL ordinaryMin=minRead==kAXErrorSuccess&&minimized&&CFEqual(minimized,kCFBooleanFalse);
    id fullValue=flag&&CFGetTypeID(flag)==CFBooleanGetTypeID()?@((bool)CFBooleanGetValue((CFBooleanRef)flag)):NSNull.null;
    id minValue=minimized&&CFGetTypeID(minimized)==CFBooleanGetTypeID()?@((bool)CFBooleanGetValue((CFBooleanRef)minimized)):NSNull.null;
    if(flag)CFRelease(flag);if(minimized)CFRelease(minimized);
    pid_t pid=[sibling[@"pid"] intValue];uint32_t number=[sibling[@"number"] unsignedIntValue];
    id app=CFBridgingRelease(AXUIElementCreateApplication(pid));
    NSString *title=[NSString stringWithFormat:@"Nearpane Fixture %@ com.holdsnow.stage-engine-fixture-a %@",runNonce.lowercaseString,sibling[@"index"]];
    AXError appTimeout=app?AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app,.12):kAXErrorIllegalArgument;
    NPSplitReceiverRead r=NPReadSplitReceiver(appTimeout==kAXErrorSuccess?(__bridge AXUIElementRef)app:NULL,
        (__bridge AXUIElementRef)aAX,(__bridge AXUIElementRef)bAX,pid,[source[@"number"] unsignedIntValue],number,(__bridge CFStringRef)title);
    BOOL sameSibling=NPSplitReceiverMatches(r,pid,number);
    uint64_t verifiedSpace=splitMemberSpace(sibling,original,bAX,NO,NO,sameSibling);
    BOOL exact=sameSource&&sameSibling&&[sourceHome[@"verified"] isEqual:@YES]&&[state[@"currentCount"] isEqual:@1]&&
        [state[@"current"] isEqual:@(home.id)]&&[state[@"currentType"] isEqual:@0]&&
        [state[@"currentUUID"] isEqual:[[NSUUID alloc] initWithUUIDBytes:home.uuid].UUIDString]&&
        [state[@"windowForward"] isEqual:@[@(half)]]&&[state[@"ownerFullscreen"] isEqual:@YES]&&fullscreenFrame&&full&&ordinaryMin&&
        verifiedSpace==half;
    return @{@"verified":@(exact),@"sourceHome":sourceHome,@"sameOriginalSourceAX":@(sameSource),@"sameOriginalSiblingAX":@(sameSibling),
             @"nativeSpace":@(verifiedSpace),@"sibling":state,@"appTimeoutError":@(appTimeout),
             @"retainedAX":@{@"pid":@(r.pid),@"number":@(r.number),@"pidError":@(r.pidError),@"numberError":@(r.numberError),
                @"titleError":@(r.titleError),@"titleMatches":@(r.titleMatches),@"timeoutError":@(r.timeoutError),
                @"listError":@(r.listError),@"listCount":@(r.listCount),@"listComplete":@(r.complete),@"itemPIDError":@(r.itemPidError),
                @"itemNumberError":@(r.itemNumberError),@"sourceMatches":@(r.sourceMatches),@"sourceEqual":@(r.sourceEqual),
                @"siblingMatches":@(r.siblingMatches),@"siblingEqual":@(r.siblingEqual)},
             @"AXFullScreenError":@(fullRead),@"AXFullScreen":fullValue,@"AXMinimizedError":@(minRead),@"AXMinimized":minValue,
             @"fullscreenFrame":@(fullscreenFrame)};
}

static NSDictionary *visitOriginalSplitSibling(NSDictionary *sibling,NSArray *pair,NSArray *original,id ax,
                                               uint64_t half,NSArray *input,NSString *receiptDirectory) {
    NSMutableDictionary *receipt=[@{@"issued":@NO,@"physicalGestureClaimed":@NO,@"arrived":@NO} mutableCopy];
    NPStageDesktop rows[512];int count=np_stage_desktops(connection,rows,512);
    int code=splitVisitKey(rows,count,home,half);
    NSMutableArray *roster=[NSMutableArray array];
    if(count>0&&count<=512)for(int i=0;i<count;i++)[roster addObject:@{@"id":@(rows[i].id),@"kind":@(rows[i].kind),@"current":@(rows[i].current)}];
    receipt[@"orderedManagedSpaces"]=roster;receipt[@"adjacent"]=@(code>=0);receipt[@"inputBefore"]=input;
    int32_t pid=[sibling[@"pid"] intValue];
    if(code<0||NSScreen.screens.count!=1||!fixtureConsoleAvailable()||
       !ownerMatches(sibling)||NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid||
       ![input isEqual:splitHIDCounts()])return receipt;
    NSString *operation=@"visitOriginalSplitSibling";
    NSDictionary *visit=nativePickerOperation(operation,pair[0],sibling,original,half,input,receiptDirectory);
    receipt[@"systemVisit"]=visit;
    receipt[@"issued"]=@([visit[@"issued"] isEqual:@YES]);
    NSArray *postInput=visit[@"verifiedInputAfter"];
    if(![visit[@"operation"] isEqual:operation]||![visit[@"route"] isEqual:@"systemMissionControlOriginalFullscreenTileAXPress"]||
       ![visit[@"nonce"] isEqual:runNonce.lowercaseString]||![visit[@"fixturePID"] isEqual:sibling[@"pid"]]||
       ![visit[@"fixtureBirth"] isEqual:sibling[@"birth"]]||![visit[@"numbers"] isEqual:@[pair[0][@"number"],sibling[@"number"]]]||
       ![visit[@"home"] isEqual:@(home.id)]||![visit[@"nativeSpace"] isEqual:@(half)]||![visit[@"issued"] isEqual:@YES]||
       ![visit[@"axError"] isEqual:@0]||![visit[@"arrived"] isEqual:@YES]||![input isEqual:postInput])return receipt;
    NSMutableArray *reads=[NSMutableArray array];double end=NSProcessInfo.processInfo.systemUptime+4;
    do {
        NSDictionary *state=splitPhysicalSample(sibling,pair,original,NO);
        uint64_t native=originalNativeSplitSpace(sibling,original,ax,NO);
        NPStageWindow cg={0};CGRect full=CGDisplayBounds(CGMainDisplayID());
        BOOL entire=np_stage_window([sibling[@"number"] unsignedIntValue],&cg)==1&&cg.layer_zero&&cg.onboard&&
            cg.pid==pid&&cg.birth==[sibling[@"birth"] unsignedLongLongValue]&&
            fabs(cg.rect[0]-full.origin.x)<=2&&fabs(cg.rect[1]-full.origin.y)<=2&&
            fabs(cg.rect[2]-full.size.width)<=2&&fabs(cg.rect[3]-full.size.height)<=2;
        NSArray *after=splitHIDCounts();
        BOOL originalInput=[after isEqual:postInput];
        BOOL arrived=originalInput&&native==half&&entire&&[state[@"currentCount"] isEqual:@1]&&[state[@"current"] isEqual:@(half)]&&
            [state[@"currentType"] isEqual:@4]&&[state[@"ownerFullscreen"] isEqual:@YES]&&[state[@"ownerState"][@"onActiveSpace"] isEqual:@YES]&&
            NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid&&ownerMatches(sibling);
        NSDictionary *sourceHome=observe(pair[0],home.id,NO);
        arrived=arrived&&[sourceHome[@"verified"] isEqual:@YES];
        NSDictionary *sample=@{@"state":state,@"sourceHome":sourceHome,@"verified":@(arrived),@"nativeSpace":@(native),@"wholeVisibleFrame":@(entire),
                                @"inputAfter":after,@"originalInput":@(originalInput)};
        receipt[@"last"]=sample;
        if(arrived)[reads addObject:sample];else [reads removeAllObjects];
        if(reads.count==2||!originalInput)break;
        pump(.08);
    }while(NSProcessInfo.processInfo.systemUptime<end);
    receipt[@"readbacks"]=reads;receipt[@"arrived"]=[NSNumber numberWithBool:reads.count==2];
    if(reads.count==2)receipt[@"verifiedInputAfter"]=postInput;
    return receipt;
}

static NSDictionary *observeNativeSplit(NSArray *enrolled, NSArray *original, NSString *receiptDirectory) {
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
    id aAX=splitAX(a),bAX=splitAX(b);
    if(!aAX||!bAX){proof[@"reason"]=@"originalAXReceiversUnavailable";return proof;}
    NSDictionary *sourceHome=waitSplitReturn(a,pair,original,aAX),*siblingHome=waitSplitReturn(b,pair,original,bAX);
    proof[@"sourceBeforeTile"]=sourceHome;proof[@"siblingBeforeTile"]=siblingHome;
    if(![sourceHome[@"returned"] isEqual:@YES]||![siblingHome[@"returned"] isEqual:@YES]){
        proof[@"reason"]=@"originalHomeFramesNotConfirmedBeforeTile";return proof;
    }
    proof[@"reason"]=@"systemTileInputUnconfirmed";
    NSDictionary *tile=nativePickerInput(@"tile",a,b,original,receiptDirectory);proof[@"tile"]=tile;
    if(![tile[@"issued"] isEqual:@YES]||![tile[@"axError"] isEqual:@0])return proof;
    uint64_t half=0;double until=NSProcessInfo.processInfo.systemUptime+5;
    do { half=originalNativeSplitSpace(a,original,aAX,YES);if(half)break;pump(.1); } while(NSProcessInfo.processInfo.systemUptime<until);
    proof[@"reason"]=half?@"pairOrReturnUnconfirmed":@"nativeHalfSpaceUnconfirmed";
    proof[@"halfSpace"]=@(half);proof[@"sourceAfterMenu"]=splitPhysicalSample(a,pair,original,YES);
    proof[@"targetAfterMenu"]=splitPhysicalSample(b,pair,original,NO);
    NSMutableArray *matching=[NSMutableArray array];BOOL paired=NO;
    if(half){
        NSDictionary *pair=nativePickerInput(@"pair",a,b,original,receiptDirectory);proof[@"pair"]=pair;
        if([pair[@"alreadyTogether"] isEqual:@YES]||([pair[@"issued"] isEqual:@YES]&&(!pair[@"axError"]||[pair[@"axError"] isEqual:@0]))){
            until=NSProcessInfo.processInfo.systemUptime+6;
            do {
                NSDictionary *sample=nativePairSample(a,b,original,aAX,bAX);
                if([sample[@"verified"] isEqual:@YES]&&[sample[@"space"] unsignedLongLongValue]==half)[matching addObject:sample];
                else [matching removeAllObjects];
                if(matching.count==2){paired=YES;break;}pump(.1);
            } while(NSProcessInfo.processInfo.systemUptime<until);
        }
        if(!paired&&originalNativeSplitSpace(a,original,aAX,YES)==half)
            proof[@"cancel"]=nativePickerInput(@"cancelPicker",a,b,original,receiptDirectory);
    }
    proof[@"pairReadbacks"]=matching;
    BOOL cancelIssued=[proof[@"cancel"][@"issued"] isEqual:@YES];
    if(cancelIssued)proof[@"sourceAfterPickerCancel"]=waitSplitReturn(a,pair,original,aAX);
    NSMutableArray *exitRequests=[NSMutableArray array];
    BOOL sourceReturned=NO;
    for(NSDictionary *t in @[a,b]){
        if(!half||![splitMemberState(t,pair)[@"fullScreen"] isEqual:@YES])continue;
        BOOL residual=NO;NSArray *counts=nil;
        if(originalNativeSplitSpace(t,original,t==a?aAX:bAX,t==a)!=half){
            if(t!=b||!paired||!sourceReturned)continue;
            counts=splitHIDCounts();
            NSDictionary *opening=remainingSplitSibling(a,b,pair,original,aAX,bAX,half);
            if(![opening[@"verified"] isEqual:@YES]){proof[@"remainingSiblingReadbacks"]=@[opening];continue;}
            pump(.08);
            NSDictionary *closing=remainingSplitSibling(a,b,pair,original,aAX,bAX,half);
            proof[@"remainingSiblingReadbacks"]=@[opening,closing];
            if(![closing[@"verified"] isEqual:@YES])continue;
            NSDictionary *visit=visitOriginalSplitSibling(t,pair,original,bAX,half,counts,receiptDirectory);
            proof[@"visitRemainingNativeSpace"]=visit;
            if(![visit[@"arrived"] isEqual:@YES])continue;
            counts=visit[@"verifiedInputAfter"];
            residual=YES;
        }
        if(cancelIssued && t==a){
            // An Escape may still be returning the source from the chooser.
            // Only a fully presented original window in the current sole native
            // membership can now need an independent fullscreen exit.
            NSDictionary *now=splitPhysicalSample(a,pair,original,NO);
            NPStageWindow cg={0};CGRect screen=CGDisplayBounds(CGMainDisplayID());
            if([proof[@"sourceAfterPickerCancel"][@"returned"] isEqual:@YES]||
               ![now[@"currentCount"] isEqual:@1]||![now[@"current"] isEqual:@(half)]||![now[@"currentType"] isEqual:@4]||
               ![now[@"windowForward"] isEqual:@[@(half)]]||![now[@"ownerFullscreen"] isEqual:@YES]||
               np_stage_window([a[@"number"] unsignedIntValue],&cg)!=1||cg.pid!=[a[@"pid"] intValue]||
               cg.birth!=[a[@"birth"] unsignedLongLongValue]||!cg.onboard||!cg.layer_zero||
               fabs(cg.rect[0]-screen.origin.x)>2||fabs(cg.rect[1]-screen.origin.y)>2||
               fabs(cg.rect[2]-screen.size.width)>2||fabs(cg.rect[3]-screen.size.height)>2)continue;
        }
        BOOL issued=residual?exitOriginalSplitSibling(t,a,counts):ownerCommand(t,@"fullscreen");
        NSDictionary *returned=waitSplitReturn(t,pair,original,t==a?aAX:bAX);
        if(t==a)sourceReturned=issued&&[returned[@"returned"] isEqual:@YES];
        [exitRequests addObject:@{@"number":t[@"number"],@"remainingOriginalSibling":@(residual),@"acknowledged":@(issued),
            @"returnAfterRequest":returned}];
    }
    proof[@"exitRequests"]=exitRequests;proof[@"sourceAfterExit"]=splitPhysicalSample(a,pair,original,YES);
    if(paired)proof[@"reason"]=@"nativePairObserved";
    proof[@"observed"]=@(paired);return proof;
}
