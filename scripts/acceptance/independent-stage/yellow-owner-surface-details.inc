#include "yellow-surface-catalog.inc"
static NSDictionary *workerAttachments(NSDictionary *target) {
    NPStageOwnerAttachments scope = {0};
    int status = np_stage_owner_attachments(connection, [target[@"number"] unsignedIntValue],
        [target[@"pid"] intValue], [target[@"birth"] unsignedLongLongValue], &scope);
    if (status != 1) return @{@"status": @(status)};
    NSMutableArray *spaces = [NSMutableArray array], *rows = [NSMutableArray array];
    for (uint32_t i = 0; i < scope.space_count; ++i) [spaces addObject:@(scope.spaces[i])];
    for (uint32_t i = 0; i < scope.surface_count; ++i) {
        const NPStageOwnerSurface *row = &scope.surfaces[i];
        NSMutableArray *membership = [NSMutableArray array];
        for (uint32_t j = 0; j < row->membership_count; ++j) [membership addObject:@(row->membership[j])];
        [rows addObject:@{@"number": @(row->number), @"onscreen": [NSNumber numberWithBool:row->onscreen],
            @"visibleAcrossSpaces": [NSNumber numberWithBool:row->visible_across_spaces], @"layer": @(row->layer),
            @"frame": @[@(row->rect[0]), @(row->rect[1]), @(row->rect[2]), @(row->rect[3])],
            @"alpha": @(row->alpha), @"sharing":@(row->sharing), @"store":@(row->store),
            @"onscreenAttribute":row->onscreen_attribute?[NSNumber numberWithBool:row->onscreen_attribute==2]:NSNull.null, @"membership": membership}];
    }
    return @{@"status": @(status), @"spaces": spaces, @"surfaces": rows};
}

static NSArray *pairedFixtureSurfaces(YellowNumberReader reader) {
    NSMutableArray *result=[NSMutableArray array];
    for(NSDictionary *t in @[targets[0],targets[2]]){
        if(!ownerMatches(t)){[result addObject:@{@"complete":@NO,@"reason":@"originalOwner"}];continue;}
        pid_t pid=[t[@"pid"] intValue];
        NSString *bundle=t==targets[0]?@"com.holdsnow.stage-engine-fixture-a":@"com.holdsnow.stage-engine-fixture-b";
        AXUIElementRef app=AXUIElementCreateApplication(pid);CFTypeRef raw=NULL;
        AXError rc=app?AXUIElementSetMessagingTimeout(app,.10):kAXErrorFailure;
        if(rc==kAXErrorSuccess)rc=AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&raw);
        NSArray *list=rc==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFArrayGetTypeID()?(__bridge NSArray *)raw:nil;
        NSMutableArray *windows=[NSMutableArray array];
        if(list.count<=64)for(id entry in list){
            AXUIElementRef window=(__bridge AXUIElementRef)entry;pid_t owner=0;CGWindowID number=0;
            if(CFGetTypeID(window)!=AXUIElementGetTypeID()){[windows addObject:@{@"valid":@NO}];continue;}
            AXError ownerRead=AXUIElementGetPid(window,&owner);
            if(ownerRead!=kAXErrorSuccess||owner!=pid){[windows addObject:@{@"valid":@NO,@"ownerRead":@(ownerRead)}];continue;}
            AXError timeout=AXUIElementSetMessagingTimeout(window,.10);
            if(timeout!=kAXErrorSuccess){[windows addObject:@{@"valid":@NO,@"timeout":@(timeout)}];continue;}
            AXError numberRead=reader(window,&number);
            NSMutableDictionary *attrs=[@{@"valid":@YES,
                @"ownerRead":@(ownerRead),@"numberRead":@(numberRead),@"number":numberRead==kAXErrorSuccess?@(number):NSNull.null} mutableCopy];
            for(NSString *attribute in @[(__bridge NSString *)kAXRoleAttribute,(__bridge NSString *)kAXSubroleAttribute]){
                CFTypeRef rawRole=NULL;AXError status=AXUIElementCopyAttributeValue(window,(__bridge CFStringRef)attribute,&rawRole);
                NSString *role=rawRole&&CFGetTypeID(rawRole)==CFStringGetTypeID()?(__bridge NSString *)rawRole:nil;
                attrs[attribute]=@{@"status":@(status),@"value":[role hasPrefix:@"AX"]&&role.length<=64?role:NSNull.null};
                if(rawRole)CFRelease(rawRole);
            }
            [windows addObject:attrs];
        }
        NSDictionary *cg=surfaceCatalog(pid,NO),*state=readJSON([t[@"directory"] stringByAppendingPathComponent:@"state.json"]);
        NSDictionary *local=state[@"ownSurfaceCatalog"];double age=yellowNow()-[local[@"uptime"] doubleValue];
        BOOL bound=ownerMatches(t)&&[state[@"pid"] isEqual:t[@"pid"]]&&[state[@"birth"] isEqual:t[@"birth"]]&&
            [state[@"nonce"] isEqual:runNonce]&&[state[@"bundle"] isEqual:bundle]&&[[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier isEqual:bundle]&&age>=0&&age<=.4;
        NSSet *external=[NSSet setWithArray:[cg[@"surfaces"] valueForKey:@"number"]?:@[]];
        NSSet *internal=[NSSet setWithArray:[local[@"surfaces"] valueForKey:@"number"]?:@[]];
        BOOL complete=bound&&[cg[@"complete"] isEqual:@YES]&&[local[@"complete"] isEqual:@YES]&&
            [external isEqual:internal]&&list&&windows.count==list.count;
        for(NSDictionary *window in windows)complete=complete&&[window[@"valid"] isEqual:@YES];
        [result addObject:@{@"complete":@(complete),@"pid":t[@"pid"],@"birth":t[@"birth"],@"bundle":state[@"bundle"]?:NSNull.null,
            @"fixtureAge":@(age),@"fixtureBound":@(bound),@"external":cg,@"fixture":bound?local:NSNull.null,
            @"workerAttachments":workerAttachments(t),@"axWindowsRead":@(rc),@"axWindows":windows,@"documents":bound?[state[@"windows"] valueForKey:@"number"]?:@[]:@[],
            @"neverOrdered":bound?state[@"neverOrderedControls"]?:@[]:NSNull.null,
            @"ownerHidden":bound?state[@"applicationHidden"]?:NSNull.null:NSNull.null}];
        if(raw)CFRelease(raw);if(app)CFRelease(app);
    }
    return result;
}

// Query only native root attributes that can identify a window. Menu labels,
// text values and unrelated application objects are never inspected.
static NSDictionary *surfaceAXRoots(NSDictionary *t,YellowNumberReader reader) {
    if(!ownerMatches(t))return @{};
    pid_t pid=[t[@"pid"] intValue];AXUIElementRef app=AXUIElementCreateApplication(pid);
    if(!app)return @{};
    NSMutableDictionary *roots=[NSMutableDictionary dictionary];AXError limit=AXUIElementSetMessagingTimeout(app,.1);
    for(NSString *attribute in @[@"AXMenuBar",@"AXExtrasMenuBar",@"AXMainWindow",@"AXFocusedWindow",@"AXFocusedUIElement"]){
        CFTypeRef raw=NULL;AXError rc=limit==0?AXUIElementCopyAttributeValue(app,(__bridge CFStringRef)attribute,&raw):limit;
        NSMutableDictionary *row=[@{@"read":@(rc)} mutableCopy];
        if(rc==0&&raw&&CFGetTypeID(raw)==AXUIElementGetTypeID()){
            AXUIElementRef e=(AXUIElementRef)raw;pid_t owner=0;
            if(AXUIElementGetPid(e,&owner)==0&&owner==pid&&AXUIElementSetMessagingTimeout(e,.1)==0){
                CGWindowID n=0;AXError numberRead=reader(e,&n);row[@"numberRead"]=@(numberRead);if(numberRead==0)row[@"number"]=@(n);
                CFTypeRef role=NULL;if(AXUIElementCopyAttributeValue(e,kAXRoleAttribute,&role)==0&&role&&CFGetTypeID(role)==CFStringGetTypeID()){
                    NSString *value=(__bridge NSString *)role;if([value hasPrefix:@"AX"]&&value.length<=64)row[@"role"]=value;}
                if(role)CFRelease(role);
                CFTypeRef containing=NULL;AXError cw=AXUIElementCopyAttributeValue(e,kAXWindowAttribute,&containing);row[@"containingRead"]=@(cw);
                if(cw==0&&containing&&CFGetTypeID(containing)==AXUIElementGetTypeID()&&
                   AXUIElementGetPid((AXUIElementRef)containing,&owner)==0&&owner==pid){
                    n=0;numberRead=reader((AXUIElementRef)containing,&n);
                    row[@"containingNumberRead"]=@(numberRead);if(!numberRead)row[@"containingNumber"]=@(n);
                }
                if(containing)CFRelease(containing);
            }
        }
        if(raw)CFRelease(raw);roots[attribute]=row;
    }
    CFRelease(app);return roots;
}

static NSDictionary *controlMemberships(NSArray *numbers) {
    NSArray *before=allSpaces();if(!before)return @{};
    NSMutableDictionary *byNumber=[NSMutableDictionary dictionary];BOOL complete=YES;
    for(NSNumber *number in numbers){
        uint64_t ids[256];int n=np_stage_membership(connection,number.unsignedIntValue,ids,256);
        NSMutableArray *forward=[NSMutableArray array];for(int i=0;i<n;i++)[forward addObject:@(ids[i])];
        byNumber[number.stringValue]=[@{@"forwardRead":@(n),@"forward":forward,@"reverse":[NSMutableArray array]} mutableCopy];
        if(n<0)complete=NO;
    }
    NSMutableArray *failed=[NSMutableArray array];
    for(NSNumber *space in before){
        uint64_t ids[8192];int n=np_stage_occupants(connection,space.unsignedLongLongValue,ids,8192);
        if(n<0){[failed addObject:space];complete=NO;continue;}
        for(int i=0;i<n;i++){
            NSMutableArray *reverse=byNumber[@(ids[i]).stringValue][@"reverse"];if(reverse)[reverse addObject:space];
        }
    }
    NSArray *after=allSpaces();return @{@"opening":before,@"closing":after?:NSNull.null,@"failedReverse":failed,
        @"complete":[NSNumber numberWithBool:complete&&[before isEqual:after]],@"windows":byNumber};
}
static NSDictionary *documentControlSample(NSDictionary *original,AXUIElementRef window,YellowNumberReader reader) {
    NSArray *owners=pairedFixtureSurfaces(reader);
    NSMutableSet *numbers=[NSMutableSet setWithArray:[targets valueForKey:@"number"]];
    for(NSDictionary *owner in owners){
        for(NSDictionary *row in owner[@"external"][@"surfaces"])[numbers addObject:row[@"number"]];
        if([owner[@"neverOrdered"] isKindOfClass:NSArray.class])
            for(NSDictionary *control in owner[@"neverOrdered"])
                if([control[@"number"] longLongValue]>0&&[control[@"number"] unsignedLongLongValue]<=UINT32_MAX)
                    [numbers addObject:control[@"number"]];
    }
    return @{@"owners":owners,@"spaces":controlMemberships(numbers.allObjects),
        @"primaryAXRoot":surfaceAXRoots(original,reader),@"retainedOriginal":yellowReceiver(original,window,reader),
        @"physical":observe(original,home.id,YES),@"fixture":yellowFixture(original)?:NSNull.null};
}
static NSArray *documentControlPair(NSDictionary *original, AXUIElementRef window, YellowNumberReader reader) {
    NSMutableArray *pair=[NSMutableArray array];
    for(int i=0;i<2;i++){pump(.13);[pair addObject:documentControlSample(original,window,reader)];}
    return pair;
}
static BOOL documentControlDesktops(NSArray *records) {
    if((records.count!=1&&records.count!=2)||![records.lastObject[@"id"] isEqual:@(home.id)]||
       (records.count==2&&[records[0][@"id"] isEqual:records[1][@"id"]]))return NO;
    NPStageDesktop ds[512];int count=np_stage_desktops(connection,ds,512),matches=0,current=0;
    for(int i=0;i<count;i++){
        if(ds[i].current)current++;
        for(NSUInteger j=0;j<records.count;j++){
            NSUUID *uuid=[[NSUUID alloc] initWithUUIDString:records[j][@"uuid"]];
            if(uuid&&ds[i].id==[records[j][@"id"] unsignedLongLongValue]&&ds[i].kind==0&&ds[i].current==(uint32_t)(j+1==records.count)&&
               !memcmp(ds[i].display,home.display,16)&&[uuid isEqual:[[NSUUID alloc] initWithUUIDBytes:ds[i].uuid]])matches++;
        }
    }return current==1&&matches==(int)records.count;
}
static NSDictionary *originalDocumentSurfaceControl(NSArray *desktops,YellowNumberReader reader) {
    NSMutableDictionary *result=[@{@"observed":@NO,@"returned":@NO,@"takesApplicationHide":@NO} mutableCopy];
    NSDictionary *t=targets[1];NSArray *input=applicationHideHIDCounters(),*originalSpaces=allSpaces();
    if(!reader||!originalSpaces||!documentControlDesktops(desktops)||!ownerMatches(t)||!fixtureConsoleAvailable())return result;
    AXUIElementRef app=AXUIElementCreateApplication([t[@"pid"] intValue]);AXUIElementRef window=app?copyFixtureAXWindow(app,t):NULL;
    if(app)CFRelease(app);if(!window)return result;
    BOOL (^scope)(void)=^BOOL{return ownerMatches(t)&&fixtureConsoleAvailable()&&[input isEqual:applicationHideHIDCounters()]&&
        documentControlDesktops(desktops)&&[originalSpaces isEqual:allSpaces()];};
    uint32_t number=[t[@"number"] unsignedIntValue];uint64_t other=[desktops[0][@"id"] unsignedLongLongValue];
    result[@"desktops"]=desktops;result[@"number"]=@(number);result[@"before"]=documentControlPair(t,window,reader);
    BOOL bound=scope()&&waitFocusedFixture(targets[0])&&[yellowReceiver(t,window,reader)[@"verified"] isEqual:@YES]&&[observe(t,home.id,YES)[@"verified"] isEqual:@YES];
    for(NSDictionary *peer in targets)bound=bound&&[observe(peer,home.id,YES)[@"verified"] isEqual:@YES];
    if(bound){
        BOOL there=NO;
        if(desktops.count==2){
            writeCount++;int move=np_stage_move(connection,2,number,other,7);result[@"moveToOtherReturn"]=@(move);
            pump(.20);result[@"otherOrdinary"]=documentControlPair(t,window,reader);
            there=scope()&&[observe(t,other,NO)[@"verified"] isEqual:@YES];result[@"otherOrdinaryConfirmed"]=@(there);
            uint64_t places[32];int n=np_stage_membership(connection,number,places,32);
            BOOL ours=n>0&&n<=2,away=NO;for(int i=0;i<n;i++){ours=ours&&(places[i]==other||places[i]==home.id);away|=places[i]==other;}
            if(scope()&&ours&&away&&[yellowReceiver(t,window,reader)[@"originalIdentity"] isEqual:@YES]){
                writeCount++;result[@"moveBackReturn"]=@(np_stage_move(connection,2,number,home.id,15));
            }
        }else result[@"otherOrdinaryNotRun"]=@"secondDesktopNotAvailable";
        pump(.20);result[@"homeAfterMove"]=documentControlPair(t,window,reader);
        BOOL homeAgain=scope()&&[observe(t,home.id,YES)[@"verified"] isEqual:@YES]&&[yellowReceiver(t,window,reader)[@"verified"] isEqual:@YES];
        result[@"homeAfterMoveConfirmed"]=@(homeAgain);
        NSDictionary *fixture=yellowFixture(t);
        if(homeAgain&&(![fixture[@"key"] isEqual:@NO]||![fixture[@"main"] isEqual:@NO])&&scope()){
            result[@"restoreOriginalFixtureFocus"]=@(prepareFixtureFocus(targets[0],@"document-control/restore-initial-fixture-focus"));
            fixture=yellowFixture(t);
        }
        if(homeAgain&&[fixture[@"key"] isEqual:@NO]&&[fixture[@"main"] isEqual:@NO]){
            result[@"matchAuxiliaryFrameAck"]=@(yellowVisibilityCommand(t,@"probeMatchAuxiliaryFrame",yellowNow()+2));
            if([result[@"matchAuxiliaryFrameAck"] isEqual:@YES])result[@"frameMatchedWhileVisible"]=documentControlPair(t,window,reader);
            result[@"orderOutAck"]=@(yellowVisibilityCommand(t,@"probeOrderOutDocument",yellowNow()+2));
            pump(.15);result[@"orderedOut"]=documentControlPair(t,window,reader);
            BOOL ordered=YES;for(NSDictionary *row in result[@"orderedOut"]){
                id f=row[@"fixture"];ordered=ordered&&[f isKindOfClass:NSDictionary.class]&&[f[@"visible"] isEqual:@NO]&&
                  [f[@"miniaturized"] isEqual:@NO]&&[f[@"key"] isEqual:@NO]&&[f[@"main"] isEqual:@NO]&&[row[@"spaces"][@"complete"] isEqual:@YES];
            }
            result[@"orderedOutConfirmed"]=@(ordered);
            // A native orderOut can invalidate the retained AX object. Only
            // the fixture's retained NSWindow can undo its own command.
            result[@"orderFrontAck"]=@(yellowVisibilityCommand(t,@"probeReorderDocument",yellowNow()+2));
            if([result[@"matchAuxiliaryFrameAck"] isEqual:@YES])
                result[@"restoreDocumentFrameAck"]=@(yellowVisibilityCommand(t,@"probeRestoreDocumentFrame",yellowNow()+2));
            pump(.15);result[@"homeAfterOrderFront"]=documentControlPair(t,window,reader);
            BOOL returned=scope();for(NSDictionary *peer in targets)returned=returned&&[observe(peer,home.id,YES)[@"verified"] isEqual:@YES];
            result[@"returned"]=@(returned);result[@"sameRetainedAXAfterReturn"]=yellowReceiver(t,window,reader)[@"verified"];
            result[@"observed"]=[NSNumber numberWithBool:there&&ordered&&returned&&[result[@"orderOutAck"] isEqual:@YES]&&[result[@"orderFrontAck"] isEqual:@YES]];
        }
    }
    BOOL restored=scope();
    for(int i=0;i<2&&restored;i++){
        pump(.11);
        for(NSDictionary *target in targets)restored=restored&&[observe(target,home.id,YES)[@"verified"] isEqual:@YES];
        restored=restored&&scope();
    }
    result[@"originalsReadyForIndependentYellow"]=@(restored);
    CFRelease(window);return result;
}

static NSDictionary *readFocusedAttribute(AXUIElementRef e, NSDictionary *target) {
    if(!e||!ownerMatches(target))return @{@"available":@NO};
    pid_t pid=0;AXError owner=AXUIElementGetPid(e,&pid);
    if(owner!=0||pid!=[target[@"pid"] intValue])return @{@"available":@NO,@"ownerRead":@(owner)};
    AXError limit=AXUIElementSetMessagingTimeout(e,.10);CFArrayRef names=NULL;CFTypeRef value=NULL,role=NULL;
    Boolean settable=false;
    AXError list=limit==0?AXUIElementCopyAttributeNames(e,&names):limit;
    AXError read=limit==0?AXUIElementCopyAttributeValue(e,kAXFocusedAttribute,&value):limit;
    AXError can=limit==0?AXUIElementIsAttributeSettable(e,kAXFocusedAttribute,&settable):limit;
    AXError roleRead=limit==0?AXUIElementCopyAttributeValue(e,kAXRoleAttribute,&role):limit;
    NSString *roleName=role&&CFGetTypeID(role)==CFStringGetTypeID()?(__bridge NSString *)role:nil;
    NSDictionary *out=@{@"available":@YES,@"ownerRead":@(owner),@"pid":@(pid),@"birth":target[@"birth"],
        @"namesRead":@(list),@"supportsFocused":list==0&&names?[NSNumber numberWithBool:[(__bridge NSArray *)names containsObject:(__bridge NSString *)kAXFocusedAttribute]]:NSNull.null,
        @"read":@(read),@"boolean":read==0&&value&&CFGetTypeID(value)==CFBooleanGetTypeID()?[NSNumber numberWithBool:CFBooleanGetValue((CFBooleanRef)value)]:NSNull.null,
        @"settableRead":@(can),@"settable":can==0?[NSNumber numberWithBool:settable]:NSNull.null,
        @"roleRead":@(roleRead),@"role":[roleName hasPrefix:@"AX"]&&roleName.length<=64?roleName:NSNull.null};
    if(names)CFRelease(names);if(value)CFRelease(value);if(role)CFRelease(role);return out;
}
static NSDictionary *documentFocusedAttributes(NSDictionary *target,AXUIElementRef original,YellowNumberReader reader,id *first,BOOL bind) {
    AXUIElementRef app=AXUIElementCreateApplication([target[@"pid"] intValue]);CFTypeRef raw=NULL,container=NULL;
    AXError limit=app?AXUIElementSetMessagingTimeout(app,.10):kAXErrorFailure;
    AXError focus=limit==0?AXUIElementCopyAttributeValue(app,kAXFocusedUIElementAttribute,&raw):limit;
    AXUIElementRef current=focus==0&&raw&&CFGetTypeID(raw)==AXUIElementGetTypeID()?(AXUIElementRef)raw:NULL;
    pid_t actual=0;BOOL source=current&&AXUIElementGetPid(current,&actual)==0&&actual==[target[@"pid"] intValue];
    AXError containerRead=source?AXUIElementCopyAttributeValue(current,kAXWindowAttribute,&container):kAXErrorFailure;
    BOOL same=containerRead==0&&container&&CFGetTypeID(container)==AXUIElementGetTypeID()&&CFEqual(container,original);
    CGWindowID number=0;AXError numberRead=same?reader((AXUIElementRef)container,&number):kAXErrorFailure;
    NSDictionary *fixture=yellowFixture(target);
    if(bind&&same&&numberRead==0&&number==[target[@"number"] unsignedIntValue]&&[fixture[@"firstResponderIsDocumentInput"] isEqual:@YES]&&
       [fixture[@"key"] isEqual:@YES]&&[fixture[@"active"] isEqual:@YES]&&current&&!CFEqual(current,original))*first=(__bridge id)current;
    NSDictionary *result=@{@"window":readFocusedAttribute(original,target),@"originalResponder":readFocusedAttribute((__bridge AXUIElementRef)*first,target),
        @"boundOriginalResponder":[NSNumber numberWithBool:*first!=nil],@"currentUIElementRead":@(focus),@"currentOwnerMatches":@(source),
        @"containerRead":@(containerRead),@"containerIsOriginal":@(same),@"containingNumberRead":@(numberRead),
        @"containingNumber":numberRead==0?@(number):NSNull.null,@"currentIsRetainedResponder":[NSNumber numberWithBool:current&&*first&&CFEqual(current,(__bridge AXUIElementRef)*first)],
        @"fixture":fixture?:NSNull.null,@"setAttempts":@0};
    if(container)CFRelease(container);if(raw)CFRelease(raw);if(app)CFRelease(app);return result;
}
