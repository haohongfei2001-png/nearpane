// Process-wide diagnostic for the single-document disposable fixture B. Never
// send events to an app selected by macOS, or activate one to permit a write.
#include "yellow-held-application-peer.inc"
#include "yellow-owner-surface-details.inc"
static BOOL collectSurfaceDetails;
static NSDictionary *applicationHideOwner(NSDictionary *t,AXUIElementRef original,YellowNumberReader reader,NSDictionary *held,BOOL measureSurfaces) {
    pid_t pid=[t[@"pid"] intValue];NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    BOOL bound=ownerMatches(t)&&[app.bundleIdentifier isEqual:(held?@"com.holdsnow.stage-engine-fixture-a":@"com.holdsnow.stage-engine-fixture-b")];
    NSDictionary *s=readJSON([t[@"directory"] stringByAppendingPathComponent:@"state.json"]);
    double age=yellowNow()-[s[@"uptime"] doubleValue];
    NSArray *docs=s[@"windows"];BOOL fixture=bound&&age>=0&&age<=.3&&[s[@"nonce"] isEqual:runNonce]&&
        [s[@"pid"] isEqual:t[@"pid"]]&&[s[@"birth"] isEqual:t[@"birth"]]&&[s[@"bundle"] isEqual:app.bundleIdentifier]&&
        docs.count==(held?2u:1u)&&[docs[0][@"number"] isEqual:t[@"number"]]&&[s[@"otherInteractiveWindowCount"] isEqual:@0]&&
        (!held||[docs[1][@"number"] isEqual:held[@"identity"][@"number"]]);
    AXUIElementRef owner=bound?AXUIElementCreateApplication(pid):NULL;CFTypeRef raw=NULL;
    AXError timeout=owner?AXUIElementSetMessagingTimeout(owner,.10):kAXErrorFailure;
    AXError rc=timeout;
    if(rc==kAXErrorSuccess)rc=AXUIElementCopyAttributeValue(owner,kAXWindowsAttribute,&raw);
    NSArray *windows=rc==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFArrayGetTypeID()?(__bridge NSArray *)raw:nil;
    NSUInteger originalMatches=0,peerMatches=0;
    if(windows.count<=2)for(id entry in windows){
        AXUIElementRef w=(__bridge AXUIElementRef)entry;CGWindowID number=0;pid_t actual=0;
        if(CFGetTypeID(w)!=AXUIElementGetTypeID()||AXUIElementGetPid(w,&actual)!=kAXErrorSuccess||
           actual!=pid||reader(w,&number)!=kAXErrorSuccess)continue;
        if(CFEqual(w,original)&&number==[t[@"number"] unsignedIntValue])originalMatches++;
        if(held&&CFEqual(w,(__bridge CFTypeRef)held[@"receiver"])&&number==[held[@"identity"][@"number"] unsignedIntValue])peerMatches++;
    }
    BOOL complete=originalMatches==1&&peerMatches==(held?1u:0u)&&windows.count==(held?2u:1u);
    // AXHidden is a fresh read from the identified owner. NSRunningApplication
    // properties can remain cached until the next main run-loop turn.
    CFTypeRef hiddenAttribute=NULL;
    AXError hiddenRead=timeout==kAXErrorSuccess?AXUIElementCopyAttributeValue(owner,kAXHiddenAttribute,&hiddenAttribute):timeout;
    BOOL hiddenBoolean=hiddenRead==kAXErrorSuccess&&hiddenAttribute&&CFGetTypeID(hiddenAttribute)==CFBooleanGetTypeID();
    id hiddenValue=hiddenBoolean?[NSNumber numberWithBool:CFBooleanGetValue((CFBooleanRef)hiddenAttribute)]:NSNull.null;
    if(hiddenAttribute)CFRelease(hiddenAttribute);
    NPStageOwnerCensus census={0};
    int ownerScope=measureSurfaces&&bound?np_stage_owner_surface_census([t[@"number"] unsignedIntValue],pid,[t[@"birth"] unsignedLongLongValue],&census):-1;
    NSDictionary *result=@{@"externalOwnerSurfaces":measureSurfaces?@{@"status":@(ownerScope),@"openingCount":@(census.opening_count),
        @"descriptionCount":@(census.description_count),@"closingCount":@(census.closing_count),
        @"ownerSurfaceCount":ownerScope>=0?@(census.owner_surfaces):NSNull.null,
        @"originalPresent":ownerScope>=0?[NSNumber numberWithBool:census.original_present!=0]:NSNull.null}:NSNull.null,@"axWindowsRead":@(rc),@"ownerAXCount":windows?@(windows.count):NSNull.null,
        @"allOriginalAXWindows":@(complete),@"allFixtureDocuments":@(fixture),@"primaryAXOccurrences":@(originalMatches),@"peerAXOccurrences":@(peerMatches),
        @"singletonAXWindow":[NSNumber numberWithBool:complete&&!held],@"singletonFixture":[NSNumber numberWithBool:fixture&&!held],@"appKitDocumentCount":@(docs.count),
        @"otherInteractiveWindows":s[@"otherInteractiveWindowCount"]?:NSNull.null,@"fixtureUptime":s[@"uptime"]?:NSNull.null,
        @"fixtureHidden":fixture?s[@"applicationHidden"]?:NSNull.null:NSNull.null,@"workspaceHidden":bound?@(app.hidden):NSNull.null,
        @"ownerAXHiddenRead":@(hiddenRead),@"ownerAXHidden":hiddenValue,
        @"fixtureActive":fixture?s[@"applicationActive"]:NSNull.null};
    if(raw)CFRelease(raw);if(owner)CFRelease(owner);return result;
}
// Authenticate only the observed foreground. No Apple or third-party process is addressed for activation or input.
static NSDictionary *applicationHideNaturalFront(NSDictionary *target,YellowNumberReader reader) {
    NSRunningApplication *front=frontmostApplication();pid_t pid=front.processIdentifier;uint64_t started=birth(pid);
    SecCodeRef code=NULL;SecRequirementRef req=NULL;
    OSStatus guest=pid>1?SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)@{(__bridge id)kSecGuestAttributePid:@(pid)},kSecCSDefaultFlags,&code):errSecParam;
    OSStatus requirement=SecRequirementCreateWithString(CFSTR("anchor apple"),kSecCSDefaultFlags,&req);
    OSStatus validity=guest==errSecSuccess&&requirement==errSecSuccess?SecCodeCheckValidity(code,kSecCSStrictValidate,req):errSecParam;
    CFDictionaryRef rawInfo=NULL;OSStatus info=guest==errSecSuccess?SecCodeCopySigningInformation(code,kSecCSSigningInformation,&rawInfo):guest;
    NSDictionary *sign=CFBridgingRelease(rawInfo);NSString *identifier=sign[(__bridge id)kSecCodeInfoIdentifier];NSData *hash=sign[(__bridge id)kSecCodeInfoUnique];
    BOOL apple=validity==errSecSuccess&&info==errSecSuccess&&identifier&&hash.length>0;
    BOOL signedFinder=apple&&[identifier isEqual:@"com.apple.finder"]&&[front.bundleIdentifier isEqual:identifier]&&
        [front.executableURL.path isEqual:@"/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"];
    if(req)CFRelease(req);if(code)CFRelease(code);
    AXUIElementRef app=pid>1?AXUIElementCreateApplication(pid):NULL;CFTypeRef win=NULL,role=NULL,subrole=NULL,parent=NULL,containing=NULL,roster=NULL;
    AXError rc=app?AXUIElementSetMessagingTimeout(app,.10):kAXErrorFailure;
    AXError focus=rc==kAXErrorSuccess?AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&win):rc;
    BOOL typed=focus==kAXErrorSuccess&&win&&CFGetTypeID(win)==AXUIElementGetTypeID();
    AXUIElementRef w=typed?(AXUIElementRef)win:NULL;CGWindowID number=0;pid_t owner=0;
    AXError num=w?reader(w,&number):kAXErrorFailure,ownerRC=w?AXUIElementGetPid(w,&owner):kAXErrorFailure;
    AXError rr=w?AXUIElementCopyAttributeValue(w,kAXRoleAttribute,&role):kAXErrorFailure,sr=w?AXUIElementCopyAttributeValue(w,kAXSubroleAttribute,&subrole):kAXErrorFailure;
    AXError pr=w?AXUIElementCopyAttributeValue(w,kAXParentAttribute,&parent):kAXErrorFailure,cr=w?AXUIElementCopyAttributeValue(w,kAXWindowAttribute,&containing):kAXErrorFailure;
    AXError lr=rc==kAXErrorSuccess?AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&roster):rc;
    NSArray *list=lr==kAXErrorSuccess&&roster&&CFGetTypeID(roster)==CFArrayGetTypeID()?(__bridge NSArray *)roster:nil;
    NSInteger ordinary=0;BOOL reviewed=list&&list.count<=64;
    if(reviewed)for(id entry in list){
        AXUIElementRef el=(__bridge AXUIElementRef)entry;pid_t p=0;CFTypeRef klass=NULL;
        BOOL good=CFGetTypeID(el)==AXUIElementGetTypeID()&&AXUIElementGetPid(el,&p)==kAXErrorSuccess&&p==pid&&
            AXUIElementCopyAttributeValue(el,kAXRoleAttribute,&klass)==kAXErrorSuccess&&klass&&CFGetTypeID(klass)==CFStringGetTypeID();
        if(good&&CFEqual(klass,kAXWindowRole))ordinary++;
        if(klass)CFRelease(klass);
        if(!good){reviewed=NO;break;}
    }
    BOOL parentApp=pr==kAXErrorSuccess&&parent&&CFEqual(parent,app),windowSelf=cr==kAXErrorSuccess&&containing&&CFEqual(containing,w);
    BOOL scroll=rr==kAXErrorSuccess&&role&&CFEqual(role,kAXScrollAreaRole);
    void *authority=np_stage_minimized_focus([target[@"number"] unsignedIntValue],[target[@"pid"] intValue],[target[@"birth"] unsignedLongLongValue]);
    BOOL trusted=authority!=NULL;if(authority)np_stage_release(authority);
    BOOL stable=started&&frontmostApplication().processIdentifier==pid&&birth(pid)==started;
    NSDictionary *r=@{@"pid":@(pid),@"birth":@(started),@"stable":@(stable),@"guestCode":@(guest),@"anchorCheck":@(validity),@"signingInfoRead":@(info),
        @"appleSigningIdentifier":apple?identifier:NSNull.null,@"appleCDHashBase64":apple?[hash base64EncodedStringWithOptions:0]:NSNull.null,
        @"signedSystemFinder":@(signedFinder),@"focusedWindowRead":@(focus),@"ownerRead":@(ownerRC),@"focusOwner":@(owner),@"numberRead":@(num),@"number":@(number),
        @"roleRead":@(rr),@"role":role&&CFGetTypeID(role)==CFStringGetTypeID()?(__bridge id)role:NSNull.null,
        @"subroleRead":@(sr),@"subrole":subrole&&CFGetTypeID(subrole)==CFStringGetTypeID()?(__bridge id)subrole:NSNull.null,
        @"parentRead":@(pr),@"parentIsApp":@(parentApp),@"containingWindowRead":@(cr),@"containingIsSelf":@(windowSelf),
        @"windowsRead":@(lr),@"rosterCount":list?@(list.count):NSNull.null,@"actualAXWindowRoles":reviewed?@(ordinary):NSNull.null,
        @"nativeReceiverAccepted":@(trusted),@"signedFinderDesktop":@(stable&&signedFinder&&trusted&&scroll&&parentApp&&owner==pid&&number==0&&reviewed&&ordinary==0)};
    if(win)CFRelease(win);if(role)CFRelease(role);if(subrole)CFRelease(subrole);
    if(parent)CFRelease(parent);if(containing)CFRelease(containing);if(roster)CFRelease(roster);
    if(app)CFRelease(app);return r;
}
static NSArray *applicationHidePair(NSDictionary *t,AXUIElementRef w,YellowNumberReader reader,NSArray *inventory,NSDictionary *held,BOOL duringExternalHide,BOOL measureSurfaces) {
    NSMutableArray *samples=[NSMutableArray array];
    for(int i=0;i<2;i++){
        pump(.10);
        NSDictionary *s=yellowVisibilitySample(t,w,reader),*o=applicationHideOwner(t,w,reader,held,measureSurfaces);
        BOOL bystanders=[s[@"bystanders"] count]==2;
        for(NSDictionary *other in s[@"bystanders"])bystanders=bystanders&&[other[@"verified"] isEqual:@YES];
        NSDictionary *peer=held?applicationHidePeer(held,reader,NO,@"application-hide/held-peer-read"):nil;
        // AXWindows can omit the parked nonminimized peer while its application
        // is hidden. The one remaining entry must be the very same source.
        // The absent peer must independently prove its original live AX, CG,
        // exact lease, input state and both directions of Space membership.
        BOOL projection=duringExternalHide&&held&&[peer[@"verified"] isEqual:@YES]&&
            [o[@"axWindowsRead"] isEqual:@(kAXErrorSuccess)]&&[o[@"ownerAXCount"] isEqual:@1]&&
            [o[@"primaryAXOccurrences"] isEqual:@1]&&[o[@"peerAXOccurrences"] isEqual:@0]&&
            [o[@"fixtureHidden"] isEqual:@YES]&&[o[@"workspaceHidden"] isEqual:@YES]&&[o[@"fixtureActive"] isEqual:@NO]&&
            [o[@"allFixtureDocuments"] isEqual:@YES]&&[o[@"otherInteractiveWindows"] isEqual:@0];
        BOOL roster=[o[@"allOriginalAXWindows"] isEqual:@YES]||projection;
        BOOL mini=[s[@"originalAX"][@"originalIdentity"] isEqual:@YES]&&[s[@"originalAX"][@"frameMatches"] isEqual:@YES]&&
            [s[@"originalAX"][@"minimized"] isEqual:@YES]&&[s[@"fixture"][@"miniaturized"] isEqual:@YES]&&
            [s[@"space"] isEqual:@(home.id)]&&[s[@"homeMatches"] isEqual:@1]&&[s[@"originalDesktopCurrent"] isEqual:@YES]&&
            ([s[@"cgRead"] isEqual:@0]||([s[@"cgRead"] isEqual:@1]&&[s[@"cgOnScreen"] isEqual:@NO]))&&
            [s[@"epoch"] isEqual:@(epoch)]&&bystanders&&[inventory isEqual:allSpaces()]&&[o[@"allFixtureDocuments"] isEqual:@YES]&&
            (roster||(!held&&[o[@"ownerAXCount"] isEqual:@0]));
        NSMutableDictionary *row=[@{@"physical":s,@"owner":o,@"naturalFront":applicationHideNaturalFront(t,reader),
            @"heldPeer":peer?:NSNull.null,@"onlyRetainedPeerOmittedWhileAppHidden":@(projection),@"exactOriginalOwnerScope":@(roster),@"originalMinimizedAtHome":[NSNumber numberWithBool:mini&&(!held||[peer[@"verified"] isEqual:@YES])]} mutableCopy];
        if(collectSurfaceDetails)row[@"ownerSurfaces"]=pairedFixtureSurfaces(reader);
        [samples addObject:row];
    }
    return samples;
}
static BOOL applicationHidePhase(NSArray *pair,double from,double until,BOOL hidden) {
    double prior=from;
    for(NSDictionary *row in pair){
        NSDictionary *o=row[@"owner"],*s=row[@"physical"];
        if(![o[@"allFixtureDocuments"] isEqual:@YES]||![o[@"fixtureHidden"] isEqual:@(hidden)]||
           ![o[@"workspaceHidden"] isEqual:@(hidden)]||[o[@"fixtureUptime"] doubleValue]<=prior||
           [s[@"start"] doubleValue]<from||[s[@"end"] doubleValue]>until)return NO;
        prior=[o[@"fixtureUptime"] doubleValue];
    }
    return pair.count==2;
}
static NSDictionary *yellowApplicationHide(NSMutableDictionary *t,AXUIElementRef w,YellowNumberReader reader,BOOL naturalVisible,BOOL external,NSDictionary *held) {
    NSMutableDictionary *r=[@{@"observed":@NO,@"outcome":@"sourceAdmissionUnknown",@"hideAttempts":@0,@"unhideAttempts":@0,
        @"independentOp14Attempts":@0,@"keyEvents":@0,@"keyboardIsolation":@"UNKNOWN",@"explicitExternalActivation":@NO,
        @"usedForRetirement":@NO,@"qualificationGranted":@NO} mutableCopy];
    r[@"sameOwnerHeldPeer"]=[NSNumber numberWithBool:held!=nil];r[@"visibleFixtureControl"]=@(naturalVisible);r[@"externalCalls"]=@(external);r[@"ownerCleanupAttempts"]=@0;
    r[@"hideAPI"]=external?@"NSRunningApplication.hide":@"NSApplication.hide";
    r[@"unhideAPI"]=external?@"NSRunningApplication.unhide":@"NSApplication.unhideWithoutActivation";
    NSDictionary *other=targets[0];id visible=nil;
    if(naturalVisible){
        AXUIElementRef app=AXUIElementCreateApplication([other[@"pid"] intValue]);
        if(app){visible=CFBridgingRelease(copyFixtureAXWindow(app,other));CFRelease(app);}
        if(!visible||AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)visible,.10)!=kAXErrorSuccess)return r;
    }
    NSArray *inventory=allSpaces();if(!inventory)return r;
    double start=yellowNow(),deadline=start+3;NSArray *before=applicationHidePair(t,w,reader,inventory,held,NO,NO);r[@"before"]=before;
    r[@"beforeHandoffOp14Attempts"]=@0;r[@"start"]=@(start);r[@"outcome"]=@"originalApplicationScopeUnconfirmed";
    if(!applicationHidePhase(before,start,deadline,NO)||!fixtureConsoleAvailable())return r;
    for(NSDictionary *row in before){
        NSDictionary *natural=row[@"naturalFront"];
        if(![row[@"originalMinimizedAtHome"] isEqual:@YES]||![row[@"physical"][@"noFocus"] isEqual:@YES]||
           ![row[@"physical"][@"exactDockTileCount"] isEqual:@1]||![natural[@"stable"] isEqual:@YES]||
           ![natural[@"pid"] isEqual:t[@"pid"]]||![natural[@"birth"] isEqual:t[@"birth"]]||
           ![natural[@"focusedWindowRead"] isEqual:@(kAXErrorNoValue)]||![natural[@"nativeReceiverAccepted"] isEqual:@NO])return r;
    }
    r[@"confirmedNoAdmissibleReceiverBeforeHandoff"]=@YES;
    NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:[t[@"pid"] intValue]];
    if(!ownerMatches(t)||![app.bundleIdentifier isEqual:(held?@"com.holdsnow.stage-engine-fixture-a":@"com.holdsnow.stage-engine-fixture-b")]||app.hidden||app.terminated||
       frontmostApplication().processIdentifier!=app.processIdentifier||yellowNow()>=deadline)return r;
    r[@"hideAttempts"]=@1;
    if(external)r[@"externalHideBoolResult"]=@([app hide]);
    else r[@"ownerHideAcknowledged"]=@(yellowVisibilityCommand(t,@"probeHideSingletonOwner",deadline));
    double sent=yellowNow();
    NSArray *hidden=applicationHidePair(t,w,reader,inventory,held,external,NO);r[@"afterHide"]=hidden;
    BOOL hiddenConfirmed=applicationHidePhase(hidden,sent,deadline,YES);r[@"appHideConfirmed"]=@(hiddenConfirmed);
    r[@"outcome"]=@"originalApplicationUnhideUnconfirmed";
    if(!ownerMatches(t)||!fixtureConsoleAvailable())return r;
    if(external){
        // This is the same running process and the original, independently
        // bound singleton document. A raw hide result never authorizes unhide.
        BOOL bound=hiddenConfirmed&&[inventory isEqual:allSpaces()]&&!app.terminated&&app.hidden;
        for(NSDictionary *row in hidden)bound=bound&&[row[@"originalMinimizedAtHome"] isEqual:@YES]&&
            [row[@"exactOriginalOwnerScope"] isEqual:@YES]&&[row[@"owner"][@"allFixtureDocuments"] isEqual:@YES];
        if(held)bound=bound&&[held[@"hid"] isEqual:applicationHideHIDCounters()];
        if(!bound){
            r[@"outcome"]=@"externalUnhideSourceUnconfirmed";
            if(app.hidden){r[@"ownerCleanupAttempts"]=@1;
                r[@"cleanupAcknowledged"]=@(yellowVisibilityCommand(t,@"probeUnhideWithoutActivation",yellowNow()+3));}
            return r;
        }
        r[@"unhideAttempts"]=@1;r[@"externalUnhideBoolResult"]=@([app unhide]);
    } else {
        // Undo the owner-only diagnostic even after a delayed acknowledgment.
        r[@"unhideAttempts"]=@1;r[@"unhideAcknowledged"]=@(yellowVisibilityCommand(t,@"probeUnhideWithoutActivation",yellowNow()+3));
    }
    double unhidden=yellowNow();NSArray *after=applicationHidePair(t,w,reader,inventory,held,NO,NO);
    r[external?@"afterExternalUnhide":@"afterUnhideWithoutActivation"]=after;
    BOOL unhideConfirmed=applicationHidePhase(after,unhidden,unhidden+3,NO);r[@"appUnhideConfirmed"]=@(unhideConfirmed);
    if(!unhideConfirmed){
        if(external&&ownerMatches(t)&&app.hidden&&fixtureConsoleAvailable()){
            r[@"ownerCleanupAttempts"]=@1;r[@"cleanupAcknowledged"]=@(yellowVisibilityCommand(t,@"probeUnhideWithoutActivation",yellowNow()+3));
        }
        return r;
    }
    if(!hiddenConfirmed||(!external&&(![r[@"unhideAcknowledged"] isEqual:@YES]||![r[@"ownerHideAcknowledged"] isEqual:@YES]))){
        r[@"outcome"]=@"originalAppHideUnconfirmed";return r;}
    BOOL ownerReactivated=YES,ownerRemainedInactive=YES;
    for(NSDictionary *row in after){
        NSDictionary *natural=row[@"naturalFront"],*owner=row[@"owner"];
        BOOL same=[natural[@"pid"] isEqual:t[@"pid"]]&&[natural[@"birth"] isEqual:t[@"birth"]];
        ownerReactivated=ownerReactivated&&[natural[@"stable"] isEqual:@YES]&&same&&[owner[@"fixtureActive"] isEqual:@YES];
        ownerRemainedInactive=ownerRemainedInactive&&[natural[@"stable"] isEqual:@YES]&&!same&&[owner[@"fixtureActive"] isEqual:@NO];
    }
    r[@"sourceReactivatedOnUnhide"]=ownerReactivated?@YES:(ownerRemainedInactive?@NO:NSNull.null);
    if(external&&ownerReactivated){
        BOOL remainedMini=YES,visibleKey=YES;
        for(NSDictionary *row in after){
            NSDictionary *s=row[@"physical"];
            remainedMini=remainedMini&&[row[@"originalMinimizedAtHome"] isEqual:@YES]&&[s[@"noFocus"] isEqual:@YES]&&[s[@"exactDockTileCount"] isEqual:@1];
            visibleKey=visibleKey&&[s[@"known"] isEqual:@YES]&&[s[@"originalFocus"] isEqual:@YES]&&
                [s[@"originalAX"][@"minimized"] isEqual:@NO]&&[s[@"fixture"][@"main"] isEqual:@YES]&&
                [s[@"cgOnScreen"] isEqual:@YES]&&[s[@"exactDockTileCount"] isEqual:@0];
        }
        r[@"outcome"]=remainedMini?@"externalUnhideReactivatedOriginalWithNativeMinimization":
            (visibleKey?@"externalUnhideReactivatedOriginalVisibleKey":@"externalUnhideReactivatedOriginalEndpointIncomplete");
        r[@"observed"]=@(remainedMini||visibleKey);return r;
    }
    if(external&&!ownerRemainedInactive){r[@"outcome"]=@"originalActivityAfterExternalUnhideUnknown";return r;}
    NSDictionary *first=after[0][@"physical"],*last=after[1][@"physical"];
    for(NSDictionary *row in after)if(![row[@"originalMinimizedAtHome"] isEqual:@YES]){
        r[@"outcome"]=@"originalMinimizedReceiverOrGeometryUnavailableAfterUnhide";return r;}
    NSDictionary *front=last[@"closingFront"];BOOL stable=YES;
    for(NSDictionary *s in @[first,last])for(NSDictionary *f in @[s[@"openingFront"],s[@"closingFront"]])
        stable=stable&&[f[@"workspacePID"] isEqual:front[@"workspacePID"]]&&[f[@"workspaceBirth"] isEqual:front[@"workspaceBirth"]]&&
            [f[@"workspaceBirth"] unsignedLongLongValue]>0&&[f[@"openingProcess"][@"birth"] isEqual:f[@"closingProcess"][@"birth"]];
    r[@"stableNaturalFront"]=@(stable);r[@"naturalFrontChanged"]=@(![front[@"workspacePID"] isEqual:t[@"pid"]]);
    if(!stable){r[@"outcome"]=@"naturalFrontUnstable";return r;}
    uint32_t n=[t[@"number"] unsignedIntValue];pid_t pid=[t[@"pid"] intValue];uint64_t birthTime=[t[@"birth"] unsignedLongLongValue];
    id focus=CFBridgingRelease(np_stage_minimized_focus(n,pid,birthTime));
    BOOL authorized=focus&&np_stage_confirm_minimized_focus((__bridge void *)focus,n,pid,birthTime);
    r[@"nativeFocusGuard"]=@(authorized);
    if(naturalVisible){
        BOOL natural=YES;
        NSDictionary *one=yellowVisibleReceiverSample(t,w,other,(__bridge AXUIElementRef)visible,reader,NO);pump(.10);
        NSDictionary *two=yellowVisibleReceiverSample(t,w,other,(__bridge AXUIElementRef)visible,reader,NO);
        r[@"naturalVisibleBeforeConversion"]=@[one,two];
        for(NSDictionary *s in @[one,two])natural=natural&&[s[@"complete"] isEqual:@YES]&&
            [s[@"receiverFixture"][@"uptime"] doubleValue]>unhidden;
        natural=natural&&[two[@"receiverFixture"][@"uptime"] doubleValue]>[one[@"receiverFixture"][@"uptime"] doubleValue];
        if(!natural){
            BOOL elsewhere=![front[@"workspacePID"] isEqual:other[@"pid"]];
            r[@"outcome"]=elsewhere?@"systemSelectedAnotherForegroundProcess":@"enrolledVisibleReceiverUnconfirmed";
            r[@"observed"]=@(elsewhere);return r;
        }
    }
    if(!authorized){r[@"outcome"]=@"originalRemainsMinimizedWithoutNativeFocusAuthority";r[@"observed"]=@YES;return r;}
    if(!ownerMatches(t)||!fixtureConsoleAvailable()||![inventory isEqual:allSpaces()]||(held&&![held[@"hid"] isEqual:applicationHideHIDCounters()]))return r;
    r[@"independentOp14Attempts"]=@1;NPRequest request=windowRequest(t);NPReceipt receipt={0};
    request.timeout_ms=3000;double began=yellowNow(),end=began+3;t[@"attempted"]=@YES;writeCount++;
    BOOL accepted=requestBefore(&request,NP_HIDE_MINIMIZED,@"application-hide/independent-op14",&receipt,end)&&
        yellowOwnedReceipt(&request,&receipt,NP_HIDDEN|NP_OWNED,0);
    r[@"op14Status"]=@(receipt.status);r[@"op14Detail"]=@(receipt.detail);r[@"op14Begin"]=@(began);r[@"op14Deadline"]=@(end);
    if(!accepted){r[@"outcome"]=@"independentGuardedOp14Unconfirmed";return r;}
    uint64_t park=receipt.native_id;t[@"parking"]=@(park);t[@"hidden"]=@YES;r[@"parking"]=@(park);
    NPRequest read=windowRequest(t);double remaining=end-yellowNow();
    r[@"outcome"]=@"independentOriginalReadbackUnconfirmed";if(remaining<=.001)return r;
    read.timeout_ms=(uint32_t)(remaining*1000);
    if(!requestBefore(&read,NP_READBACK,@"application-hide/readback",&receipt,end)||
       !yellowOwnedReceipt(&read,&receipt,NP_AX_VALID|NP_CG_VALID|NP_MEMBERSHIP_VALID|NP_HIDDEN|NP_OWNED,park))return r;
    NSMutableArray *rows=[NSMutableArray array];r[@"hiddenReadbacks"]=rows;double beat=yellowNow();
    if(naturalVisible){
        for(int i=0;i<2;i++){
            pump(.10);
            NSDictionary *row=yellowVisibleReceiverSample(t,w,other,(__bridge AXUIElementRef)visible,reader,YES);
            NSInteger tiles=yellowOriginalDockTiles(t);[rows addObject:@{@"physical":row,@"dockTiles":@(tiles)}];
            if(![row[@"complete"] isEqual:@YES]||tiles!=0||[row[@"end"] doubleValue]>end||
               [row[@"receiverFixture"][@"uptime"] doubleValue]<=beat||
               !np_stage_confirm_minimized_focus((__bridge void *)focus,n,pid,birthTime))return r;
            beat=[row[@"receiverFixture"][@"uptime"] doubleValue];
        }
        if(yellowNow()<end)pump(end-yellowNow());
        if(collectSurfaceDetails)r[@"afterTicketOwnerSurfaces"]=pairedFixtureSurfaces(reader);
        NSDictionary *pre=yellowVisibleReceiverSample(t,w,other,(__bridge AXUIElementRef)visible,reader,YES);r[@"beforeKey"]=pre;
        r[@"outcome"]=@"naturalVisibleKeyboardUnknown";if(![pre[@"complete"] isEqual:@YES])return r;
        NSDictionary *key=sendYellowKey(other,NO,NO,(__bridge AXUIElementRef)visible,reader);r[@"independentKeyboard"]=key;
        NSDictionary *post=yellowVisibleReceiverSample(t,w,other,(__bridge AXUIElementRef)visible,reader,YES);r[@"afterKey"]=post;
        r[@"keyEvents"]=@([key[@"sent"] boolValue]?1:0);
        if(![post[@"complete"] isEqual:@YES]||![key[@"verified"] isEqual:@YES]||![key[@"appDeliveries"] isEqual:@1]||
           ![key[@"appUnassignedDeliveries"] isEqual:@0]||![key[@"receiverWindows"] isEqual:@[other[@"number"]]])return r;
        r[@"outcome"]=@"naturallySelectedVisibleFixtureReceivedKey";r[@"keyboardIsolation"]=@"onlyEnrolledVisibleFixtureReceived";r[@"observed"]=@YES;return r;
    }
    for(int i=0;i<2;i++){
        pump(.10);NSMutableDictionary *row=[parkedOwnerSample(t,w,reader) mutableCopy];[rows addObject:row];
        if(held){NSDictionary *peer=applicationHidePeer(held,reader,NO,@"application-hide/held-peer-after-conversion");row[@"heldPeer"]=peer;
            if(![peer[@"verified"] isEqual:@YES]||[peer[@"end"] doubleValue]>end)return r;}
        NSDictionary *s=row[@"sample"],*f=s[@"front"];
        if(![s[@"physicalComplete"] isEqual:@YES]||![f[@"workspacePID"] isEqual:front[@"workspacePID"]]||
           ![f[@"workspaceBirth"] isEqual:front[@"workspaceBirth"]]||[f[@"sameOriginalAXObject"] isEqual:@YES]||
           ![row[@"windowSpace"] isEqual:@(park)]||![row[@"parkedMatches"] isEqual:@1]||![row[@"cgOnScreen"] isEqual:@NO]||
           ![row[@"cgOriginalAndFrame"] isEqual:@YES]||![row[@"dockTile"] isEqual:@0]||
           ![s[@"fixture"][@"miniaturized"] isEqual:@NO]||![s[@"fixture"][@"key"] isEqual:@NO]||
           ![s[@"fixture"][@"main"] isEqual:@NO]||[s[@"fixture"][@"uptime"] doubleValue]<=beat||
           [row[@"end"] doubleValue]>end)return r;
        if(!np_stage_confirm_minimized_focus((__bridge void *)focus,n,pid,birthTime))return r;
        beat=[s[@"fixture"][@"uptime"] doubleValue];
    }
    r[@"outcome"]=@"originalParkedAfterNaturalApplicationHandoff";r[@"observed"]=@YES;return r;
}
