// The series keeps the three initial AX objects across the repeated pair.
// Each boundary reacquires the actual windows and independently checks the
// ordinary desktop, both directions of membership and the original CG frames.
static id seriesAXFlag(AXUIElementRef window,CFStringRef field) {
    CFTypeRef raw=NULL;
    AXError error=window?AXUIElementCopyAttributeValue(window,field,&raw):kAXErrorInvalidUIElement;
    id result=CFBridgingRelease(raw);
    return error==kAXErrorSuccess&&result&&CFGetTypeID((__bridge CFTypeRef)result)==CFBooleanGetTypeID()?result:NSNull.null;
}

static NSDictionary *splitSeriesHome(NSArray *enrolled,NSArray *original,NSArray *receivers) {
    NSMutableArray *positive=[NSMutableArray array];
    NSDictionary *last=nil;
    double deadline=NSProcessInfo.processInfo.systemUptime+2.5;
    do {
        double start=NSProcessInfo.processInfo.systemUptime;
        NSArray *before=allSpaces();
        NPStageDesktop desktops[512],active={0};
        int count=np_stage_desktops(connection,desktops,512),currents=0;
        if(count>0&&count<=512)for(int i=0;i<count;i++)if(desktops[i].current){active=desktops[i];currents++;}
        BOOL atHome=currents==1&&active.kind==0&&active.id==home.id&&!memcmp(active.uuid,home.uuid,16)&&!memcmp(active.display,home.display,16);
        NSMutableArray *windows=[NSMutableArray array];BOOL all=atHome&&receivers.count==3;
        for(NSUInteger index=0;index<enrolled.count;index++) {
            NSDictionary *target=enrolled[index];
            NSMutableDictionary *row=[observe(target,home.id,YES) mutableCopy];
            id current=splitAX(target);
            BOOL same=current&&index<receivers.count&&CFEqual((__bridge CFTypeRef)current,(__bridge CFTypeRef)receivers[index]);
            row[@"sameOriginalAX"]=@(same);
            row[@"axFullscreen"]=seriesAXFlag((__bridge AXUIElementRef)current,CFSTR("AXFullScreen"));
            row[@"axMinimized"]=seriesAXFlag((__bridge AXUIElementRef)current,kAXMinimizedAttribute);
            all=all&&same&&[row[@"verified"] isEqual:@YES]&&[row[@"axFullscreen"] isEqual:@NO]&&[row[@"axMinimized"] isEqual:@NO];
            [windows addObject:row];
        }
        NSArray *after=allSpaces();BOOL inventory=[before isEqual:original]&&[after isEqual:original];
        BOOL verified=all&&inventory&&enrolled.count==3;
        last=@{@"start":@(start),@"end":@(NSProcessInfo.processInfo.systemUptime),@"inventoryBefore":before?:NSNull.null,
            @"inventoryAfter":after?:NSNull.null,@"originalInventoryRestored":@(inventory),@"windows":windows,@"verified":@(verified),
            @"currentCount":@(currents),@"current":@(active.id),@"currentType":@(active.kind),
            @"currentUUID":[[NSUUID alloc] initWithUUIDBytes:active.uuid].UUIDString,@"originalHomeCurrent":@(atHome)};
        if(verified)[positive addObject:last];else [positive removeAllObjects];
        if(positive.count==2)break;
        pump(.06);
    } while(NSProcessInfo.processInfo.systemUptime<deadline);
    return @{@"verified":[NSNumber numberWithBool:positive.count==2],@"reads":positive,@"last":last?:NSNull.null};
}

static BOOL saveSplitSeries(NSDictionary *report) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
    return [data writeToFile:[outDirectory stringByAppendingPathComponent:@"split-series.json"] atomically:YES];
}

static NSDictionary *observeNativeSplitSeries(NSArray *enrolled,NSArray *original,NSNumber *requested) {
    NSMutableArray *pairs=[NSMutableArray array];NSMutableArray *receivers=[NSMutableArray array];
    NSMutableDictionary *report=[@{@"nonce":runNonce,@"originalInventory":original,@"home":@(home.id),@"observed":@NO,
                                   @"reason":@"invalidSeriesRequest",@"requested":requested,@"pairs":pairs} mutableCopy];
    if((![requested isEqual:@1]&&![requested isEqual:@2])||enrolled.count!=3||!original.count)return report;
    for(NSUInteger i=0;i<requested.unsignedIntegerValue;i++) {
        [pairs addObject:[@{@"ordinal":@(i+1),@"status":@"NOT_RUN"} mutableCopy]];
    }
    for(NSDictionary *target in enrolled) {
        id ax=ownerMatches(target)?splitAX(target):nil;
        if(!ax){report[@"reason"]=@"originalAXCensusUnavailable";saveSplitSeries(report);return report;}
        [receivers addObject:ax];
    }
    for(NSMutableDictionary *pair in pairs) {
        NSString *leaf=[NSString stringWithFormat:@"pair-%@",pair[@"ordinal"]];
        NSString *directory=[outDirectory stringByAppendingPathComponent:leaf];
        if(mkdir(directory.fileSystemRepresentation,0700)!=0){report[@"reason"]=@"pairEvidenceDirectoryMustBeNew";break;}
        pair[@"directory"]=leaf;pair[@"opening"]=splitSeriesHome(enrolled,original,receivers);
        if(![pair[@"opening"][@"verified"] isEqual:@YES]){pair[@"status"]=@"BLOCKED";report[@"reason"]=@"threeOriginalsNotReady";break;}
        pair[@"status"]=@"IN_PROGRESS";
        if(!saveSplitSeries(report)){report[@"reason"]=@"openingReceiptUnavailable";return report;}
        NSDictionary *operation=observeNativeSplit(enrolled,original,directory);
        pair[@"operation"]=operation;pair[@"closing"]=splitSeriesHome(enrolled,original,receivers);
        BOOL helpersExited=YES;
        NSMutableArray *actions=[@[operation[@"tile"]?:@{},operation[@"pair"]?:@{}] mutableCopy];
        if(operation[@"visitRemainingNativeSpace"][@"systemVisit"])[actions addObject:operation[@"visitRemainingNativeSpace"][@"systemVisit"]];
        for(NSDictionary *action in actions){
            NSDictionary *child=action[@"helperProcess"];
            helpersExited=helpersExited&&[child[@"pid"] intValue]>0&&[child[@"terminated"] isEqual:@YES]&&[child[@"exit"] isEqual:@0];
        }
        if(![operation[@"observed"] isEqual:@YES]||!helpersExited||![pair[@"closing"][@"verified"] isEqual:@YES]){
            pair[@"status"]=@"INCOMPLETE";report[@"reason"]=@"pairOrThreeOriginalsNotReturned";break;
        }
        pair[@"status"]=@"OBSERVED";
        if(!saveSplitSeries(report)){report[@"reason"]=@"closingReceiptUnavailable";return report;}
    }
    if([pairs.lastObject[@"status"] isEqual:@"OBSERVED"]){report[@"observed"]=@YES;report[@"reason"]=@"allPairsAndOriginalsObserved";}
    if(!saveSplitSeries(report)){report[@"observed"]=@NO;report[@"reason"]=@"finalPairReceiptUnavailable";}
    return report;
}
