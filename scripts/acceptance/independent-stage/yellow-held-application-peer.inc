// No keyboard or mouse input is needed in this no-other-visible-window arm.
static NSArray *applicationHideHIDCounters(void) {
    CGEventType kinds[]={kCGEventKeyDown,kCGEventKeyUp,kCGEventFlagsChanged,kCGEventLeftMouseDown,kCGEventLeftMouseUp,
        kCGEventRightMouseDown,kCGEventRightMouseUp,kCGEventOtherMouseDown,kCGEventOtherMouseUp,kCGEventScrollWheel};
    NSMutableArray *counts=[NSMutableArray array];
    for(size_t i=0;i<sizeof(kinds)/sizeof(kinds[0]);i++)
        [counts addObject:@(CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,kinds[i]))];
    return counts;
}
// Each original gets a fresh native CG inventory sandwich. Counts describe
// the whole owner across all layers and Spaces. This only measures surfaces.
static NSDictionary *heldApplicationCGScope(NSDictionary *t) {
    NPStageOwnerCensus census={0};
    int code=np_stage_owner_surface_census([t[@"number"] unsignedIntValue],[t[@"pid"] intValue],
                                           [t[@"birth"] unsignedLongLongValue],&census);
    return @{@"status":@(code),@"openingCount":@(census.opening_count),@"describedCount":@(census.description_count),
        @"closingCount":@(census.closing_count),@"ownerSurfaces":code>=0?@(census.owner_surfaces):NSNull.null,
        @"originalPresent":code>=0?[NSNumber numberWithBool:census.original_present!=0]:NSNull.null};
}
static NSDictionary *applicationHidePeer(NSDictionary *held,YellowNumberReader reader,BOOL homeward,NSString *phase) {
    NSDictionary *peer=targets[1],*original=held[@"identity"];
    uint32_t number=[original[@"number"] unsignedIntValue];uint64_t slot=[original[@"parking"] unsignedLongLongValue],currentEpoch=0;
    uint64_t expected=homeward?home.id:slot;
    BOOL identity=[held[@"generation"] isEqual:generation.UUIDString]&&np_engine_epoch(engine,&currentEpoch)==NP_OK&&
        [held[@"epoch"] isEqual:@(currentEpoch)]&&currentEpoch==epoch&&ownerMatches(peer)&&slot&&slot!=home.id;
    for(NSString *k in @[@"number",@"pid",@"birth",@"group",@"member",@"lifetime",@"frame",@"parking"])
        identity=identity&&[peer[k] isEqual:original[k]];
    NSDictionary *ax=yellowReceiver(peer,(__bridge AXUIElementRef)held[@"receiver"],reader),*cg=observe(peer,expected,homeward);
    uint64_t forward[128],members[8192];int n=np_stage_membership(connection,number,forward,128);
    int slotCount=np_stage_occupants(connection,slot,members,8192),atSlot=0;
    for(int i=0;i<slotCount;i++)if(members[i]==number)atSlot++;
    int homeCount=np_stage_occupants(connection,home.id,members,8192),atHome=0;
    for(int i=0;i<homeCount;i++)if(members[i]==number)atHome++;
    NPRequest request=windowRequest(peer);NPReceipt receipt={0};request.timeout_ms=800;
    BOOL dispatched=identity&&requestBefore(&request,NP_READBACK,phase,&receipt,yellowNow()+.90);
    uint32_t flags=NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID|(homeward?NP_VISIBLE:(NP_HIDDEN|NP_OWNED));
    BOOL read=dispatched&&receipt.epoch==currentEpoch&&!memcmp(request.intent,receipt.intent,16)&&
        receipt.native_id==expected&&(receipt.flags&flags)==flags&&!(receipt.flags&(homeward?NP_HIDDEN:NP_VISIBLE));
    // An emptied disposable slot can have been destroyed by RESTORE. A
    // successful global inventory read distinguishes that from an AX/CG error.
    NSArray *spaces=allSpaces();BOOL removed=homeward&&spaces&&![spaces containsObject:@(slot)];
    BOOL location=n==1&&forward[0]==expected&&homeCount>=0&&atHome==(homeward?1:0)&&
        ((slotCount>=0&&atSlot==(homeward?0:1))||removed);
    NSDictionary *sourceCG=heldApplicationCGScope(targets[0]),*peerCG=heldApplicationCGScope(peer);
    NSArray *input=applicationHideHIDCounters();NSDictionary *fixture=yellowFixture(peer);
    NSDictionary *front=yellowFront(peer,(__bridge AXUIElementRef)held[@"receiver"],reader);
    // While held the sibling must never become the application's key/main
    // document or the positively identified global focused AX receiver.
    BOOL document=fixture&&[fixture[@"miniaturized"] isEqual:@NO]&&
        (homeward||([fixture[@"key"] isEqual:@NO]&&[fixture[@"main"] isEqual:@NO]&&![front[@"sameOriginalAXObject"] isEqual:@YES]));
    BOOL valid=identity&&read&&location&&document&&[ax[@"verified"] isEqual:@YES]&&[cg[@"verified"] isEqual:@YES]&&[held[@"hid"] isEqual:input];
    return @{@"verified":@(valid),@"originalIdentity":@(identity),@"generation":generation.UUIDString,@"epoch":@(currentEpoch),
        @"number":@(number),@"group":original[@"group"],@"member":original[@"member"],@"lifetime":original[@"lifetime"],
        @"sourceFrame":original[@"frame"],@"originalParking":@(slot),@"home":@(home.id),@"forwardCount":@(n),
        @"forward":n==1?@(forward[0]):NSNull.null,@"slotRead":@(slotCount),@"slotMatches":@(atSlot),@"slotRemoved":@(removed),
        @"homeRead":@(homeCount),@"homeMatches":@(atHome),@"originalAX":ax,@"ownerDocument":fixture?:NSNull.null,
        @"rawFront":front,@"physical":cg,@"hidCounters":input,@"sourceCGInventory":sourceCG,@"peerCGInventory":peerCG,
        @"nativeReadbackVerified":@(read),@"status":@(receipt.status),@"flags":@(receipt.flags),@"nativeSpace":@(receipt.native_id),
        @"ownedCount":@(receipt.owned),@"end":@(yellowNow())};
}
static NSDictionary *applicationHideReturnPeer(NSDictionary *held,YellowNumberReader reader) {
    NSMutableDictionary *peer=targets[1];
    NSDictionary *before=applicationHidePeer(held,reader,NO,@"application-hide/held-peer-before-return");
    BOOL restored=show(peer,@"application-hide/restore-original-peer");
    NSDictionary *a=applicationHidePeer(held,reader,YES,@"application-hide/peer-home-first");pump(.10);
    NSDictionary *b=applicationHidePeer(held,reader,YES,@"application-hide/peer-home-second");
    BOOL confirmed=restored&&[before[@"verified"] isEqual:@YES]&&[a[@"verified"] isEqual:@YES]&&[b[@"verified"] isEqual:@YES];
    return @{@"stillOwnedBeforeReturn":before,@"nativeRestore":@(restored),@"first":a,@"second":b,@"confirmed":@(confirmed)};
}
