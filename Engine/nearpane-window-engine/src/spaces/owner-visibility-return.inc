// Preparing this obligation performs no application or window write. The only
// recovery operation here is observing that the original owner is visible again
// (or positively gone), then retiring its durable marker.
#import <AppKit/AppKit.h>

@interface NPOriginalOwnerReturn : NSObject {
@public
    NPRequest request;
    uint64_t ticket;
    BOOL durable,sealAttempted,mayHaveDispatched;
    int originalReturnObservation;
    double observedAt;
    uint32_t hid[5];
    int32_t connection;
    id originalAX,applicationAX;
    NSRunningApplication *application;
    NPOwnerVisibilityJournal *journal;
    NSData *bytes;
}
@end
@implementation NPOriginalOwnerReturn
@end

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
static int ownerVisibilityObservation(NPOriginalOwnerReturn *token,BOOL preparing) {
    const NPRequest *r=&token->request;
    int before=originalOwnerProcess(r->pid,r->birth);
    if(before!=1)return before==0&&!preparing?2:0; // 2 is the original process positively gone.
    if(token->application.processIdentifier!=r->pid||token->application.terminated||token->application.hidden)return 0;
    AXUIElementRef app=(__bridge AXUIElementRef)token->applicationAX,original=(__bridge AXUIElementRef)token->originalAX;
    pid_t owner=0;CFTypeRef raw=NULL;
    if(!original||AXUIElementGetPid(app,&owner)!=kAXErrorSuccess||owner!=r->pid||
       AXUIElementCopyAttributeValue(app,kAXHiddenAttribute,&raw)!=kAXErrorSuccess||!raw){if(raw)CFRelease(raw);return 0;}
    BOOL unhidden=CFGetTypeID(raw)==CFBooleanGetTypeID()&&!CFBooleanGetValue((CFBooleanRef)raw);CFRelease(raw);raw=NULL;
    if(!unhidden)return 0;
    AXError windows=AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&raw);
    BOOL one=windows==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFArrayGetTypeID()&&CFArrayGetCount(raw)==1&&
        CFEqual(CFArrayGetValueAtIndex(raw,0),original);
    if(raw)CFRelease(raw);
    NPStageOwnerCensus census={0};
    if(!one||np_stage_owner_surface_census(r->window,r->pid,r->birth,&census)!=1||
       np_stage_check_bound_minimized((__bridge void *)token->originalAX,r->window,r->pid,r->birth,0)!=1||
       np_stage_is_minimized((__bridge void *)token->originalAX)!=1||!ownerReturnAtHome(token))return 0;
    if(preparing){
        uint32_t input[5];np_stage_input_counts(input);
        if(memcmp(input,token->hid,sizeof(input))||!token->application.active||
           NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=r->pid)return 0;
        raw=NULL;AXError focus=AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&raw);
        BOOL noFocus=focus==kAXErrorNoValue&&!raw;
        if(raw)CFRelease(raw);
        np_stage_input_counts(input);
        if(!noFocus||memcmp(input,token->hid,sizeof(input))||!token->application.active||
           NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=r->pid)return 0;
    }
    return originalOwnerProcess(r->pid,r->birth)==1?1:0;
}
void *np_stage_prepare_owner_return(const void *request,uint64_t ticket,int32_t connection,void *receiver,
                                   const uint32_t hid[5],int32_t *durable) {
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
        if(!token->applicationAX||!token->application||AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)token->applicationAX,.10)!=kAXErrorSuccess||
           ownerVisibilityObservation(token,YES)!=1)return NULL;
        @synchronized(token->journal){
            if(visibilityMarkerState(token->journal)!=0)return NULL;
            *durable=writeVisibilityRecord(token->journal,identity);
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
        if(!token->durable||token->sealAttempted||ownerVisibilityObservation(token,YES)!=1)return 0;
        @synchronized(token->journal){
            token->sealAttempted=YES;
            NSString *intent=[[[NSUUID alloc] initWithUUIDBytes:token->request.intent] UUIDString].lowercaseString;
            BOOL complete=sealVisibilityRecord(token->journal,token->bytes,token->ticket,intent);
            token->bytes=token->journal->record;
            if(!complete){ token->durable=NO;return 0; }
            // Nothing was dispatched while the file was being flushed. Refuse
            // any input, identity or foreground change across that interval.
            if(ownerVisibilityObservation(token,YES)!=1)return 0;
            token->mayHaveDispatched=YES;
            return 1;
        }
    }
}
int32_t np_stage_abort_unsent_owner_return(void *handle) {
    @autoreleasepool {
        if(!handle)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        if(token->mayHaveDispatched)return 0;
        @synchronized(token->journal){
            return removeVisibilityRecord(token->journal,token->bytes,!token->durable);
        }
    }
}
int32_t np_stage_observe_owner_return(void *handle) {
    @autoreleasepool {
        if(!handle)return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        token->originalReturnObservation=ownerVisibilityObservation(token,NO);
        token->observedAt=NSProcessInfo.processInfo.systemUptime;
        return token->originalReturnObservation;
    }
}
int32_t np_stage_complete_owner_return(void *handle,int32_t prior) {
    @autoreleasepool {
        if(!handle||(prior!=1&&prior!=2))return 0;
        NPOriginalOwnerReturn *token=(__bridge NPOriginalOwnerReturn *)handle;
        if(!token->mayHaveDispatched||token->originalReturnObservation!=prior||NSProcessInfo.processInfo.systemUptime<=token->observedAt)return 0;
        token->originalReturnObservation=0;
        if(ownerVisibilityObservation(token,NO)!=prior)return 0;
        @synchronized(token->journal){
            return removeVisibilityRecord(token->journal,token->bytes,!token->durable);
        }
    }
}
