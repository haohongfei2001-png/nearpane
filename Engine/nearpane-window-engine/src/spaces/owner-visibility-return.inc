// The original worker retains both AX objects and its durable marker. Recovery
// may undo only the original owner hide, never activate an application.
#import <AppKit/AppKit.h>
#import <Security/Security.h>
#include "owner-return-scope.inc"

@interface NPOriginalOwnerReturn : NSObject {
@public
    NPRequest request;
    uint64_t ticket;
    BOOL durable,sealAttempted,mayHaveDispatched,hideAttempted,unhideAttempted,externalReturnObserved,otherReceiverObserved;
    NSArray *returnFocus;
    int originalReturnObservation;
    BOOL finderFrontmostGapAttempted;
    double observedAt;
    uint32_t hid[5],observedHID[5];
    BOOL observedForRelease;
    int32_t connection;
    id originalAX,applicationAX;
    NPOriginalOwnerScope *scope;
    NSRunningApplication *application;
    NPOwnerVisibilityJournal *journal;
    NSData *bytes;
}
@end
@implementation NPOriginalOwnerReturn
@end

static void *minimizedFocusObservation(uint32_t n,int32_t pid,uint64_t started,NPOriginalOwnerReturn *postUnhide,int32_t *readError);

static int originalOwnerProcess(int32_t pid,uint64_t expected) {
    if(pid<=1||!expected)return -1;
    struct proc_bsdinfo info={0};errno=0;
    int n=proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info));
    if(n<=0&&errno==ESRCH)return 0;
    if(n!=sizeof(info)||info.pbi_pid!=(uint32_t)pid||info.pbi_uid!=getuid()||
       !info.pbi_start_tvsec||info.pbi_start_tvusec>=1000000)return -1;
    return info.pbi_start_tvsec*1000000+info.pbi_start_tvusec==expected?1:0;
}
static NSDictionary *ownerReturnIdentity(const NPRequest *r,uint64_t ticket,const uint32_t hid[5]) {
    if(!r||!ticket||!hid||r->size!=sizeof(*r)||r->version!=NP_ENGINE_ABI||r->backend!=NP_SPACES||
       r->operation!=NP_HIDE_MINIMIZED||r->pid<=1||!r->birth||!r->window||!r->native_id||!r->epoch||
       !isfinite(r->frame.x)||!isfinite(r->frame.y)||!isfinite(r->frame.width)||!isfinite(r->frame.height)||
       r->frame.width<=0||r->frame.height<=0)return nil;
    const uint8_t empty[16]={0};
    const uint8_t *ids[]={r->intent,r->group,r->display,r->native_space,r->member,r->lifetime,r->generation};
    NSArray *names=@[@"intent",@"group",@"display",@"nativeSpace",@"member",@"lifetime",@"generation"];
    NSMutableDictionary *row=[@{@"pid":@(r->pid),@"birth":@(r->birth),@"window":@(r->window),@"home":@(r->native_id),
        @"epoch":@(r->epoch),@"ticket":@(ticket),@"frame":@[@(r->frame.x),@(r->frame.y),@(r->frame.width),@(r->frame.height)],
        @"hid":@[@(hid[0]),@(hid[1]),@(hid[2]),@(hid[3]),@(hid[4])]} mutableCopy];
    for(NSUInteger i=0;i<names.count;i++){
        if(!memcmp(empty,ids[i],sizeof(empty)))return nil;
        row[names[i]]=[[[NSUUID alloc] initWithUUIDBytes:ids[i]] UUIDString].lowercaseString;
    }
    return row;
}
static BOOL ownerReturnAtHome(NPOriginalOwnerReturn *token) {
    const NPRequest *r=&token->request;
    uint64_t spaces[16],members[8192];NPStageDesktop desktops[128];int matches=0,current=0;
    int count=np_stage_occupants(token->connection,r->native_id,members,8192);
    if(count<0||np_stage_membership(token->connection,r->window,spaces,16)!=1||spaces[0]!=r->native_id)return NO;
    for(int i=0;i<count;i++)if(members[i]==r->window)matches++;
    int n=np_stage_desktops(token->connection,desktops,128);
    for(int i=0;i<n;i++)if(desktops[i].id==r->native_id&&desktops[i].kind==0&&desktops[i].current&&
        !memcmp(desktops[i].uuid,r->native_space,16)&&!memcmp(desktops[i].display,r->display,16))current++;
    double frame[4];
    NPStageWindow window={0};
    const double expected[]={r->frame.x,r->frame.y,r->frame.width,r->frame.height};
    if(matches!=1||current!=1||np_stage_window(r->window,&window)!=1||window.pid!=r->pid||window.birth!=r->birth||
       window.number!=r->window||!window.layer_zero||window.onboard||
       np_stage_original_ax_frame((__bridge void *)token->originalAX,frame)!=1)return NO;
    for(int i=0;i<4;i++)if(fabs(frame[i]-expected[i])>1||fabs(window.rect[i]-expected[i])>1)return NO;
    return YES;
}
static BOOL returnReceiverOnOriginalDesktop(NPOriginalOwnerReturn *token,NSArray *focus) {
    if(focus.count!=4)return NO;
    pid_t pid=[focus[0] intValue];uint64_t started=[focus[1] unsignedLongLongValue];
    uint32_t number=[focus[2] unsignedIntValue];
    if(pid==token->request.pid||originalOwnerProcess(pid,started)!=1)return NO;
    if(number){
        uint64_t spaces[16],members[8192];int matches=0;
        if(np_stage_membership(token->connection,number,spaces,16)!=1||spaces[0]!=token->request.native_id)return NO;
        int n=np_stage_occupants(token->connection,token->request.native_id,members,8192);
        for(int i=0;i<n;i++)if(members[i]==number)matches++;
        return matches==1;
    }
    // The existing focus witness already requires Finder's exact executable
    // and positive desktop AX structure. Verify the process signature too.
    SecCodeRef code=NULL;SecRequirementRef req=NULL;
    OSStatus rc=SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)@{(__bridge id)kSecGuestAttributePid:@(pid)},kSecCSDefaultFlags,&code);
    if(rc==errSecSuccess)rc=SecRequirementCreateWithString(CFSTR("anchor apple and identifier \"com.apple.finder\""),kSecCSDefaultFlags,&req);
    if(rc==errSecSuccess)rc=SecCodeCheckValidity(code,kSecCSStrictValidate,req);
    if(req)CFRelease(req);if(code)CFRelease(code);
    return rc==errSecSuccess&&originalOwnerProcess(pid,started)==1;
}
static BOOL ownerHiddenValue(AXError read,CFTypeRef raw,BOOL expected) {
    return read==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFBooleanGetTypeID()&&
        CFBooleanGetValue((CFBooleanRef)raw)==expected;
}
static int ownerAXHiddenState(AXUIElementRef app,pid_t pid,AXError *readError) {
    pid_t owner=0;
    if(readError)*readError=kAXErrorIllegalArgument;
    if(!app||AXUIElementGetPid(app,&owner)!=kAXErrorSuccess||owner!=pid)return -1;
    CFTypeRef raw=NULL;
    AXError read=AXUIElementCopyAttributeValue(app,kAXHiddenAttribute,&raw);
    if(readError)*readError=read;
    int state=ownerHiddenValue(read,raw,YES)?1:(ownerHiddenValue(read,raw,NO)?0:-1);
    if(raw)CFRelease(raw);
    return state;
}
static BOOL ownerAXHiddenMatches(AXUIElementRef app,pid_t pid,BOOL expected) {
    return ownerAXHiddenState(app,pid,NULL)==(expected?1:0);
}
// New input may settle only a release of this worker's already observed
// hide. It may never establish the natural receiver or resume the old ticket.
static const uint32_t *ownerObservationInput(NPOriginalOwnerReturn *token,BOOL releasing,const uint32_t current[5]) {
    if(!releasing||!token->durable||!token->mayHaveDispatched||!token->hideAttempted||
       token->returnFocus.count!=4||token->externalReturnObserved||token->otherReceiverObserved)return token->hid;
    for(unsigned i=0;i<5;i++)if(current[i]<token->hid[i])return token->hid;
    return current;
}
static BOOL ownerUnhideInputMatches(NPOriginalOwnerReturn *token,BOOL releasing,const uint32_t current[5]) {
    return token->observedForRelease==releasing&&memcmp(token->observedHID,current,sizeof(token->hid))==0&&
        (releasing||memcmp(token->hid,current,sizeof(token->hid))==0);
}
static int readOwnerVisibility(NPOriginalOwnerReturn *token,BOOL preparing,BOOL releasing,const uint32_t expectedHID[5],BOOL classifyFinderGap) {
    const NPRequest *r=&token->request;
    int before=originalOwnerProcess(r->pid,r->birth);
    if(before!=1)return before==0&&!preparing?2:0; // 2 is the original process positively gone.
    if(token->application.processIdentifier!=r->pid||token->application.terminated)return 0;
    AXUIElementRef app=(__bridge AXUIElementRef)token->applicationAX,original=(__bridge AXUIElementRef)token->originalAX;
    CFTypeRef raw=NULL;
    if(!original)return 0;
    AXError hiddenRead=kAXErrorSuccess;
    int axHidden=ownerAXHiddenState(app,r->pid,&hiddenRead);
    if(axHidden<0){
        // An unavailable AX read grants no write or receiver. Only this already
        // dispatched transaction may reread within its existing deadline.
        if(hiddenRead!=kAXErrorCannotComplete||preparing||releasing||
           !token->durable||!token->mayHaveDispatched||!token->hideAttempted||
           token->externalReturnObserved||token->otherReceiverObserved)return 0;
        uint32_t counts[5];np_stage_input_counts(counts);
        if(memcmp(counts,expectedHID,sizeof(counts))||
           np_stage_check_bound_minimized((void *)original,r->window,r->pid,r->birth,0)!=1||
           np_stage_is_minimized((void *)original)!=1||!ownerReturnAtHome(token))return 0;
        NSArray *receiver=token->returnFocus;
        pid_t front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
        if(receiver){
            if(receiver.count!=4)return 0;
            if(front!=[receiver[0] intValue]){
                uint64_t generation=birth(front);
                if(generation&&originalOwnerProcess(front,generation)==1&&
                   NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==front)token->otherReceiverObserved=YES;
                return 0;
            }
            if(originalOwnerProcess(front,[receiver[1] unsignedLongLongValue])!=1)return 0;
        }
        np_stage_input_counts(counts);
        if(memcmp(counts,expectedHID,sizeof(counts))||originalOwnerProcess(r->pid,r->birth)!=1||
           (receiver&&NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=front))return 0;
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesOwnerVisibilityPending\",\"ticket\":%llu,\"appKitHidden\":%s,\"axHidden\":%d,\"axError\":%d,\"afterUnhide\":%s,\"uptime\":%.9f}\n",
            (unsigned long long)token->ticket,token->application.hidden?"true":"false",axHidden,hiddenRead,
            token->unhideAttempted?"true":"false",NSProcessInfo.processInfo.systemUptime);
        return 8;
    }
    // NSRunningApplication.hidden/active are main-run-loop caches. They cannot
    // veto a fresh read from this retained, PID-checked application AX object.
    BOOL hidden=axHidden==1;
    BOOL pendingHide=!preparing&&!releasing&&token->durable&&token->mayHaveDispatched&&
        token->hideAttempted&&!token->unhideAttempted&&!token->returnFocus&&
        !token->externalReturnObserved&&!token->otherReceiverObserved;
    if(hidden&&(preparing||!token->mayHaveDispatched||!token->hideAttempted||token->externalReturnObserved||token->otherReceiverObserved))return 0;
    if(!ownerScopeMatches(token->scope,app,original,hidden,NO)||
       np_stage_check_bound_minimized((__bridge void *)token->originalAX,r->window,r->pid,r->birth,0)!=1||
       np_stage_is_minimized((__bridge void *)token->originalAX)!=1)return 0;
    if(!ownerReturnAtHome(token)){
        if(token->hideAttempted&&getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesOwnerReturnRejected\",\"reason\":\"original-home\",\"ticket\":%llu,\"window\":%u,\"afterUnhide\":%s}\n",
            (unsigned long long)token->ticket,r->window,token->unhideAttempted?"true":"false");
        return 0;
    }
    BOOL waitingForHide=!preparing&&!hidden&&token->hideAttempted&&!token->unhideAttempted;
    // The retained receiver exists only after an actual, fully observed hide.
    // If someone else returned the source before our unhide, release may
    // acknowledge its visibility without stealing the current user's focus.
    BOOL externallyReturned=waitingForHide&&token->returnFocus.count==4;
    if(externallyReturned&&!releasing)return 0;
    // The strict original-front proof authorizes the one hide. After dispatch,
    // AXHidden and macOS's foreground handoff can arrive in either order. An
    // unfinished observation grants neither a receiver nor a window operation.
    if(preparing||(waitingForHide&&!externallyReturned&&!pendingHide)){
        uint32_t input[5];np_stage_input_counts(input);
        if(memcmp(input,expectedHID,sizeof(input))||
           NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=r->pid)return 0;
        raw=NULL;AXError focus=AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&raw);
        CFArrayRef names=NULL;
        BOOL noFocus=focus==kAXErrorNoValue&&!raw&&
            AXUIElementCopyAttributeNames(app,&names)==kAXErrorSuccess&&names&&
            CFArrayContainsValue(names,CFRangeMake(0,CFArrayGetCount(names)),kAXFocusedWindowAttribute);
        if(names)CFRelease(names);
        if(raw)CFRelease(raw);
        CFTypeRef active=NULL;
        AXError activeRead=AXUIElementCopyAttributeValue(app,kAXFrontmostAttribute,&active);
        BOOL originalFront=ownerHiddenValue(activeRead,active,YES);
        if(active)CFRelease(active);
        np_stage_input_counts(input);
        if(!noFocus||!originalFront||memcmp(input,expectedHID,sizeof(input))||
           NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=r->pid)return 0;
    }
    if(pendingHide&&waitingForHide){
        uint32_t input[5];np_stage_input_counts(input);
        if(memcmp(input,expectedHID,sizeof(input)))return 0;
    }
    NSArray *receiver=token->returnFocus;
    BOOL finderFrontmostGap=NO,waitingForReceiver=NO;
    if(hidden||token->unhideAttempted){
        // The external receiver was chosen by macOS. It is sampled, never
        // activated or sent input. Keep the original CFEqual receiver across reads.
        uint32_t counts[5];np_stage_input_counts(counts);
        if(memcmp(counts,expectedHID,sizeof(counts)))return 0;
        pid_t currentFront=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
        if(currentFront<=1)return 0;
        if(receiver&&currentFront!=[receiver[0] intValue]){
            uint64_t generation=birth(currentFront);
            if(generation&&originalOwnerProcess(currentFront,generation)==1&&
               NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==currentFront)token->otherReceiverObserved=YES;
            return 0;
        }
        if(currentFront==r->pid){
            if(!pendingHide)return 0;
            waitingForReceiver=YES;
        }
        if(!waitingForReceiver){
            if(!receiver&&(!hidden||token->unhideAttempted))return 0;
            BOOL afterUnhide=classifyFinderGap&&!token->finderFrontmostGapAttempted&&!preparing&&!releasing&&!hidden&&
                token->unhideAttempted&&token->hideAttempted&&
                token->durable&&token->mayHaveDispatched&&!token->otherReceiverObserved&&!token->externalReturnObserved&&
                receiver.count==4&&[receiver[2] unsignedIntValue]==0;
            int32_t readError=0;
            NSArray *now=CFBridgingRelease(minimizedFocusObservation(r->window,r->pid,r->birth,
                afterUnhide?token:nil,afterUnhide?&readError:NULL));
            finderFrontmostGap=afterUnhide&&!now&&readError==kAXErrorCannotComplete;
            if(!finderFrontmostGap){
                if(now.count!=4||[now[0] intValue]!=currentFront)return 0;
                if(receiver&&!CFEqual((__bridge CFTypeRef)receiver,(__bridge CFTypeRef)now)){
                    token->otherReceiverObserved=YES;
                    if(token->unhideAttempted&&getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
                        "{\"event\":\"spacesOwnerReturnRejected\",\"reason\":\"receiver-cfequal\",\"ticket\":%llu,\"expectedPID\":%d,\"expectedBirth\":%llu,\"expectedWindow\":%u,\"observedPID\":%d,\"observedBirth\":%llu,\"observedWindow\":%u}\n",
                        (unsigned long long)token->ticket,[receiver[0] intValue],[receiver[1] unsignedLongLongValue],
                        [receiver[2] unsignedIntValue],[now[0] intValue],[now[1] unsignedLongLongValue],[now[2] unsignedIntValue]);
                    return 0;
                }
                receiver=now;
            }
            if(!returnReceiverOnOriginalDesktop(token,receiver))return 0;
            np_stage_input_counts(counts);
            BOOL sameInput=memcmp(counts,expectedHID,sizeof(counts))==0;
            // Keep the original short circuit; diagnostics never repeat a skipped read.
            pid_t closingFront=-1;int receiverState=-2;
            if(!sameInput||
               (closingFront=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier)!=currentFront||
               (receiverState=originalOwnerProcess(currentFront,[receiver[1] unsignedLongLongValue]))!=1){
                if(token->unhideAttempted&&getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
                    "{\"event\":\"spacesOwnerReturnRejected\",\"reason\":\"%s\",\"ticket\":%llu,\"expectedFront\":%d,\"observedFront\":%d,\"receiverBirth\":%llu,\"receiverState\":%d,\"expectedHID\":[%u,%u,%u,%u,%u],\"observedHID\":[%u,%u,%u,%u,%u]}\n",
                    !sameInput?"receiver-input":(closingFront!=currentFront?"receiver-front":"receiver-birth"),
                    (unsigned long long)token->ticket,currentFront,closingFront,[receiver[1] unsignedLongLongValue],receiverState,
                    expectedHID[0],expectedHID[1],expectedHID[2],expectedHID[3],expectedHID[4],
                    counts[0],counts[1],counts[2],counts[3],counts[4]);
                return 0;
            }
        }
    }
    if(originalOwnerProcess(r->pid,r->birth)!=1)return 0;
    AXError closingError=kAXErrorSuccess;
    int closingHidden=ownerAXHiddenState(app,r->pid,&closingError);
    if(closingHidden!=(hidden?1:0)){
        // Our hide or unhide may complete while this same original proof is
        // being read. That unfinished observation grants no visibility or write;
        // the existing transaction deadline must still yield a complete visible
        // owner census before a window can move or clear its minimization.
        BOOL pending=!preparing&&!releasing&&token->durable&&token->mayHaveDispatched&&
            token->hideAttempted&&!token->externalReturnObserved&&!token->otherReceiverObserved&&
            ((token->unhideAttempted&&hidden&&closingHidden==0)||
             (pendingHide&&!hidden&&closingHidden==1)||
             ((pendingHide||token->unhideAttempted)&&closingHidden<0&&closingError==kAXErrorCannotComplete));
        if(pending&&pendingHide){
            uint32_t input[5];np_stage_input_counts(input);
            if(memcmp(input,expectedHID,sizeof(input)))return 0;
        }
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesOwnerVisibilityClosing\",\"ticket\":%llu,\"openingHidden\":%s,\"closingHidden\":%d,\"axError\":%d,\"afterUnhide\":%s,\"pending\":%s,\"uptime\":%.9f}\n",
            (unsigned long long)token->ticket,hidden?"true":"false",closingHidden,closingError,
            token->unhideAttempted?"true":"false",pending?"true":"false",NSProcessInfo.processInfo.systemUptime);
        return pending?8:0;
    }
    if(pendingHide&&(waitingForHide||waitingForReceiver)){
        uint32_t counts[5];np_stage_input_counts(counts);
        if(memcmp(counts,expectedHID,sizeof(counts)))return 0;
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesOwnerHidePending\",\"ticket\":%llu,\"axHidden\":%s,\"waitingForReceiver\":%s,\"uptime\":%.9f}\n",
            (unsigned long long)token->ticket,hidden?"true":"false",waitingForReceiver?"true":"false",NSProcessInfo.processInfo.systemUptime);
        return 8;
    }
    if(finderFrontmostGap)return 7; // Incomplete observation, never a visibility or focus confirmation.
    if(hidden&&!token->returnFocus)token->returnFocus=receiver;
    // A dispatched hide may still arrive. The original visible state cannot
    // discharge its marker until the hidden transition and return are proved.
    if(externallyReturned){token->externalReturnObserved=YES;return 6;}
    if(waitingForHide)return 4;
    return hidden?3:1;
}
static int ownerVisibilityObservation(NPOriginalOwnerReturn *token,BOOL preparing,BOOL releasing,const uint32_t expectedHID[5]) {
    return readOwnerVisibility(token,preparing,releasing,expectedHID,NO);
}
void *np_stage_prepare_owner_return(const void *request,uint64_t ticket,int32_t connection,void *receiver,
                                   const uint32_t hid[5],const void *peerRequest,uint64_t parking,void *peerAX,int32_t *durable) {
    @autoreleasepool {
        if(!durable)return NULL;
        *durable=0;
        const NPRequest *r=request;NSDictionary *identity=ownerReturnIdentity(r,ticket,hid);
        if(!identity||!visibilityJournal||!receiver||connection<=0||CFGetTypeID(receiver)!=AXUIElementGetTypeID())return NULL;
        NPOriginalOwnerReturn *token=[NPOriginalOwnerReturn new];
        token->request=*r;token->ticket=ticket;token->connection=connection;memcpy(token->hid,hid,sizeof(token->hid));
        token->originalAX=(__bridge id)receiver;token->applicationAX=CFBridgingRelease(AXUIElementCreateApplication(r->pid));
        token->application=[NSRunningApplication runningApplicationWithProcessIdentifier:r->pid];
        token->journal=visibilityJournal;
        NPOriginalOwnerScope *scope=[NPOriginalOwnerScope new];
        scope->source=r->window;scope->pid=r->pid;scope->generation=r->birth;scope->home=r->native_id;scope->connection=connection;
        NSMutableDictionary *record=[identity mutableCopy];const NPRequest *peer=peerRequest;
        if(peer||peerAX||parking){
            const uint8_t empty[16]={0};
            if(!peer||!peerAX||!parking||parking==r->native_id||CFGetTypeID(peerAX)!=AXUIElementGetTypeID()||
               peer->size!=sizeof(*peer)||peer->version!=NP_ENGINE_ABI||peer->backend!=NP_SPACES||peer->operation!=NP_READBACK||
               peer->pid!=r->pid||peer->birth!=r->birth||!peer->window||peer->window==r->window||peer->native_id!=r->native_id||
               peer->epoch!=r->epoch||memcmp(peer->intent,r->intent,16)||memcmp(peer->generation,r->generation,16)||
               memcmp(peer->display,r->display,16)||memcmp(peer->native_space,r->native_space,16)||
               !memcmp(peer->group,r->group,16)||!memcmp(peer->member,r->member,16)||!memcmp(peer->lifetime,r->lifetime,16)||
               !memcmp(peer->group,empty,16)||!memcmp(peer->member,empty,16)||!memcmp(peer->lifetime,empty,16))return NULL;
            double frame[]={peer->frame.x,peer->frame.y,peer->frame.width,peer->frame.height};
            for(int i=0;i<4;i++)if(!isfinite(frame[i])||(i>=2&&frame[i]<=0))return NULL;
            scope->peerAX=(__bridge id)peerAX;scope->peer=peer->window;scope->parking=parking;memcpy(scope->peerFrame,frame,sizeof(frame));
            record[@"heldPeer"]=@{@"number":@(peer->window),@"parking":@(parking),
                @"group":[[[NSUUID alloc] initWithUUIDBytes:peer->group] UUIDString].lowercaseString,
                @"member":[[[NSUUID alloc] initWithUUIDBytes:peer->member] UUIDString].lowercaseString,
                @"lifetime":[[[NSUUID alloc] initWithUUIDBytes:peer->lifetime] UUIDString].lowercaseString};
        }
        scope->baseline=ownerScopeCapture(scope,NO);if(!scope->baseline)return NULL;
        record[@"originalOtherSurfaces"]=scope->baseline;record[@"originalSpaces"]=scope->spaces;token->scope=scope;
        if(!token->applicationAX||!token->application||AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)token->applicationAX,.10)!=kAXErrorSuccess||
           ownerVisibilityObservation(token,YES,NO,token->hid)!=1)return NULL;
        @synchronized(token->journal){
            if(visibilityMarkerState(token->journal)!=0)return NULL;
            *durable=writeVisibilityRecord(token->journal,record);
            token->durable=*durable==1;token->bytes=token->journal->record;
            if(!token->bytes)return NULL;
        }
        return (void *)CFBridgingRetain(token);
    }
}
// Seal the dispatch uncertainty before the future authorized caller issues
// any application request. A crash already leaves the original durable marker.
int32_t np_stage_seal_owner_return(void *handle) {
    @autoreleasepool {
        if(!handle)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        if(!token->durable||token->sealAttempted||ownerVisibilityObservation(token,YES,NO,token->hid)!=1)return 0;
        @synchronized(token->journal){
            token->sealAttempted=YES;
            NSString *intent=[[[NSUUID alloc] initWithUUIDBytes:token->request.intent] UUIDString].lowercaseString;
            BOOL complete=sealVisibilityRecord(token->journal,token->bytes,token->ticket,intent);
            token->bytes=token->journal->record;
            if(!complete){ token->durable=NO;return 0; }
            // Nothing was dispatched while the file was being flushed. Refuse
            // any input, identity or foreground change across that interval.
            if(ownerVisibilityObservation(token,YES,NO,token->hid)!=1)return 0;
            token->mayHaveDispatched=YES;
            return 1;
        }
    }
}
// Retire only the original front application's last proven minimized window.
// No desktop receiver or other process is selected by this command.
int32_t np_stage_hide_original_owner(void *handle,const void *authority,int32_t (*allowed)(const void *)) {
    @autoreleasepool {
        if(!handle||!authority||!allowed)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        @synchronized(token->journal){
            if(!token->durable||!token->mayHaveDispatched||token->hideAttempted||token->unhideAttempted||
               token->returnFocus||!originalVisibilityRecord(token->journal,token->bytes,NO)||
               ownerVisibilityObservation(token,YES,NO,token->hid)!=1)return 0;
            uint32_t counts[5];np_stage_input_counts(counts);
            if(memcmp(counts,token->hid,sizeof(counts))||!allowed(authority))return 0;
            token->hideAttempted=YES;
            BOOL issued=[token->application hide];
            if(getenv("NP_SPACES_LAUNCH_TRACE"))
                fprintf(stderr,"{\"event\":\"spacesOriginalOwnerHideAttempt\",\"ticket\":%llu,\"pid\":%d,\"apiResult\":%s}\n",
                    (unsigned long long)token->ticket,token->request.pid,issued?"true":"false");
            return 1;
        }
    }
}
// Copy the same AX receiver that macOS selected while the source was hidden.
// An identifier projected into the Host receipt cannot substitute for this object.
@interface NPRetainedOwnerFocus : NSObject {
@public
    NSArray *receiver;
    NPOriginalOwnerReturn *source;
}
@end
@implementation NPRetainedOwnerFocus
@end
int32_t np_stage_original_receiver_matches(void *focus,void *ax,uint32_t number,int32_t pid,uint64_t started) {
    @autoreleasepool {
        if(!focus||!ax||!number||![(__bridge id)focus isKindOfClass:NPRetainedOwnerFocus.class])return 0;
        NSArray *receiver=((__bridge NPRetainedOwnerFocus *)focus)->receiver;
        if(receiver.count!=4||[receiver[0] intValue]!=pid||[receiver[1] unsignedLongLongValue]!=started||
           [receiver[2] unsignedIntValue]!=number||!CFEqual((CFTypeRef)ax,(__bridge CFTypeRef)receiver[3]))return 0;
        return np_stage_check_bound(ax,number,pid,started,1)==1 && np_stage_is_minimized(ax)==0;
    }
}
void *np_stage_copy_owner_return_focus(void *handle,int32_t *pid,uint64_t *started,uint32_t *number) {
    @autoreleasepool {
        if(!handle||!pid||!started||!number)return NULL;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        NSArray *receiver=token->returnFocus;
        if(!token->hideAttempted||!token->unhideAttempted||token->observedForRelease||receiver.count!=4||
           token->originalReturnObservation!=1||ownerVisibilityObservation(token,NO,NO,token->hid)!=1)return NULL;
        *pid=[receiver[0] intValue];*started=[receiver[1] unsignedLongLongValue];*number=[receiver[2] unsignedIntValue];
        NPRetainedOwnerFocus *proof=[NPRetainedOwnerFocus new];proof->receiver=receiver;proof->source=token;
        return (void *)CFBridgingRetain(proof);
    }
}
int32_t np_stage_abort_unsent_owner_return(void *handle) {
    @autoreleasepool {
        if(!handle)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        @synchronized(token->journal){
            if(token->hideAttempted)return 0;
            return removeVisibilityRecord(token->journal,token->bytes,!token->durable);
        }
    }
}
int32_t np_stage_observe_owner_return(void *handle,int32_t releasing) {
    @autoreleasepool {
        if(!handle)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        // Only this live token knows whether execution reached -hide.
        // A sealed journal alone cannot attribute a later application hide.
        @synchronized(token->journal){
            if(token->mayHaveDispatched&&!token->hideAttempted)return 5;
        }
        uint32_t current[5];np_stage_input_counts(current);
        token->observedForRelease=releasing==1;
        memcpy(token->observedHID,ownerObservationInput(token,token->observedForRelease,current),sizeof(current));
        int prior=token->originalReturnObservation;
        token->originalReturnObservation=readOwnerVisibility(token,NO,token->observedForRelease,token->observedHID,!token->observedForRelease);
        token->observedAt=NSProcessInfo.processInfo.systemUptime;
        if((token->originalReturnObservation==7||prior==7)&&getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesPostUnhideObservation\",\"ticket\":%llu,\"prior\":%d,\"read\":%d,\"releasing\":%d,\"uptime\":%.9f}\n",
            (unsigned long long)token->ticket,prior,token->originalReturnObservation,token->observedForRelease,token->observedAt);
        return token->originalReturnObservation;
    }
}
// An uncertain boolean from -unhide is not proof of delivery or restoration.
// The original marker remains until two later positive reads, even on Host EOF.
int32_t np_stage_unhide_original_owner(void *handle,int32_t release,const void *authority,int32_t (*allowed)(const void *)) {
    @autoreleasepool {
        if(!handle||!authority||!allowed)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        if(!token->durable||!token->mayHaveDispatched||!token->hideAttempted||token->unhideAttempted||!token->returnFocus||
           token->originalReturnObservation!=3||NSProcessInfo.processInfo.systemUptime<=token->observedAt)return 0;
        @synchronized(token->journal){
            BOOL releasing=release==1;
            uint32_t counts[5];np_stage_input_counts(counts);
            if(!ownerUnhideInputMatches(token,releasing,counts)||
               ownerVisibilityObservation(token,NO,releasing,token->observedHID)!=3||
               !originalVisibilityRecord(token->journal,token->bytes,NO))return 0;
            if(!allowed(authority))return 0;
            np_stage_input_counts(counts);
            if(!ownerUnhideInputMatches(token,releasing,counts))return 0;
            token->unhideAttempted=YES;token->originalReturnObservation=0;
            BOOL sent=[token->application unhide];
            if(getenv("NP_SPACES_LAUNCH_TRACE"))
                fprintf(stderr,"{\"event\":\"spacesOwnerUnhideAttempt\",\"ticket\":%llu,\"pid\":%d,\"apiResult\":%s}\n",
                        (unsigned long long)token->ticket,token->request.pid,sent?"true":"false");
            return 1;
        }
    }
}
int32_t np_stage_complete_owner_return(void *handle,int32_t prior) {
    @autoreleasepool {
        if(!handle||(prior!=1&&prior!=2&&prior!=6))return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        if(!token->mayHaveDispatched||!token->hideAttempted||token->originalReturnObservation!=prior||NSProcessInfo.processInfo.systemUptime<=token->observedAt)return 0;
        token->originalReturnObservation=0;
        if(ownerVisibilityObservation(token,NO,token->observedForRelease,token->observedHID)!=prior)return 0;
        @synchronized(token->journal){
            return removeVisibilityRecord(token->journal,token->bytes,!token->durable);
        }
    }
}
