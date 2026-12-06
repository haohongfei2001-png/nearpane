// Read-only state for the original owner. Only the source and (when supplied)
// the one independently enrolled, already parked peer may be attached anywhere.
@interface NPOriginalOwnerScope : NSObject {
@public
    uint32_t source, peer;
    int32_t pid, connection;
    uint64_t generation, home, parking;
    double peerFrame[4];
    id peerAX;
    NSDictionary *baseline;
    NSArray *spaces;
}
@end
@implementation NPOriginalOwnerScope
@end

static NSDictionary *ownerScopeSurface(const NPStageOwnerSurface *row) {
    NSMutableArray *spaces=[NSMutableArray array];
    for(uint32_t i=0;i<row->membership_count;i++)[spaces addObject:@(row->membership[i])];
    return @{@"spaces":spaces,@"onscreen":@(row->onscreen),@"visibleAcrossSpaces":@(row->visible_across_spaces),
        @"onscreenAttribute":@(row->onscreen_attribute),@"sharing":@(row->sharing),@"store":@(row->store),
        @"layer":@(row->layer),@"alpha":@(row->alpha),
        @"frame":@[@(row->rect[0]),@(row->rect[1]),@(row->rect[2]),@(row->rect[3])]};
}

static int ownerScopeRejected(uint32_t original,const char *phase,int code) {
    if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
        "{\"event\":\"spacesOriginalOwnerScopeRejected\",\"window\":%u,\"phase\":\"%s\",\"status\":%d}\n",
        original,phase,code);
    return 0;
}
static NSDictionary *ownerScopeCapture(NPOriginalOwnerScope *scope,BOOL moved) {
    NPStageOwnerAttachments all={0};
    int status=np_stage_owner_attachments(scope->connection,scope->source,scope->pid,scope->generation,&all);
    if(status!=1){ownerScopeRejected(scope->source,"complete-attachments",status);return nil;}
    NSMutableArray *spaces=[NSMutableArray array];
    for(uint32_t i=0;i<all.space_count;i++)[spaces addObject:@(all.spaces[i])];
    if(!scope->spaces){
        scope->spaces=[spaces copy];
    }else if(![scope->spaces isEqual:spaces]){
        // The original route can create exactly one new slot after returning
        // the app. Preserve every prior Space, including repeated occurrences.
        if(!moved||spaces.count!=scope->spaces.count+1)return nil;
        NSMutableArray *retained=[spaces mutableCopy];
        for(NSNumber *space in scope->spaces){
            NSUInteger at=[retained indexOfObject:space];
            if(at==NSNotFound)return nil;
            [retained removeObjectAtIndex:at];
        }
        if(retained.count!=1||[scope->spaces containsObject:retained.firstObject])return nil;
        [spaces removeObject:retained.firstObject];
        if(![scope->spaces isEqual:spaces])return nil;
    }
    NSMutableDictionary *untouched=[NSMutableDictionary dictionary];
    BOOL peerFound=NO,sourceFound=NO;
    for(uint32_t i=0;i<all.surface_count;i++){
        const NPStageOwnerSurface *row=&all.surfaces[i];
        if(row->number==scope->source){sourceFound=YES;continue;}
        if(row->number==scope->peer){
            if(row->onscreen||row->layer!=0||row->membership_count!=1||row->membership[0]!=scope->parking)return nil;
            for(int j=0;j<4;j++)if(!isfinite(row->rect[j])||fabs(row->rect[j]-scope->peerFrame[j])>1)return nil;
            peerFound=YES;
        }else if(row->onscreen||row->visible_across_spaces||row->membership_count){
            ownerScopeRejected(scope->source,"unregistered-attached-or-visible",0);return nil;
        }
        untouched[@(row->number).stringValue]=ownerScopeSurface(row);
    }
    if(!sourceFound||(scope->peer!=0)!=peerFound)return nil;
    return untouched;
}

// Read the original AX receiver directly, including when the native app-hidden
// roster omits this held original. A missing/invalid old AX is never recovered
// by assigning a freshly found object with the same window number.
static BOOL ownerScopeAX(NPOriginalOwnerScope *scope,AXUIElementRef app,AXUIElementRef source,BOOL hidden,BOOL moved) {
    CFTypeRef raw=NULL;AXError read=AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&raw);
    NSArray *list=read==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFArrayGetTypeID()?(__bridge NSArray *)raw:nil;
    NSUInteger sourceCount=0,peerCount=0;
    BOOL ok=list&&list.count<=2;
    if(ok)for(id item in list){
        CFTypeRef e=(__bridge CFTypeRef)item;
        if(CFGetTypeID(e)!=AXUIElementGetTypeID()){ok=NO;break;}
        if(CFEqual(e,source))sourceCount++;
        else if(scope->peerAX&&CFEqual(e,(__bridge CFTypeRef)scope->peerAX))peerCount++;
        else {ok=NO;break;}
    }
    if(raw)CFRelease(raw);
    if(!ok||sourceCount>1||(!moved&&sourceCount!=1)||peerCount>1||(!hidden&&peerCount!=(scope->peer?1u:0u)))return NO;
    if(!scope->peer)return peerCount==0;
    void *receiver=(__bridge void *)scope->peerAX;double measured[4];
    if(np_stage_check_bound(receiver,scope->peer,scope->pid,scope->generation,0)!=1||
       np_stage_is_minimized(receiver)!=0||np_stage_original_ax_frame(receiver,measured)!=1)return NO;
    for(int i=0;i<4;i++)if(!isfinite(measured[i])||fabs(measured[i]-scope->peerFrame[i])>1)return NO;
    return YES;
}

static BOOL ownerScopeMatches(NPOriginalOwnerScope *scope,AXUIElementRef app,AXUIElementRef source,BOOL hidden,BOOL moved) {
    if(!scope||!scope->baseline)return NO;
    if(!ownerScopeAX(scope,app,source,hidden,moved))return ownerScopeRejected(scope->source,"retained-ax-roster",0);
    uint64_t inventory[NP_STAGE_CATALOG_LIMIT];
    int count=np_stage_checked_inventory(scope->connection,inventory,NP_STAGE_CATALOG_LIMIT);
    if(count<=0)return NO;
    if(!moved){
        if((NSUInteger)count!=scope->spaces.count)return NO;
        for(int i=0;i<count;i++)if(inventory[i]!=[scope->spaces[(NSUInteger)i] unsignedLongLongValue])return NO;
    }
    if(hidden){
        // This intermediate observation can only undo this worker's own hide.
        // The global CG/AppKit description union may be incomplete during that
        // transition. Keep the retained AX originals and parked peer's exact
        // membership; the complete owner census below still precedes the hide
        // and follows the unhide, before any window move or minimization clear.
        if(moved)return NO;
        if(!scope->peer)return YES;
        uint64_t forward[NP_STAGE_SURFACE_SPACES],reverse[8192];
        if(np_stage_membership(scope->connection,scope->peer,forward,NP_STAGE_SURFACE_SPACES)!=1||
           forward[0]!=scope->parking)return NO;
        int peers=np_stage_occupants(scope->connection,scope->parking,reverse,8192),matches=0;
        if(peers<0)return NO;
        for(int i=0;i<peers;i++){
            if(reverse[i]==scope->source)return NO;
            if(reverse[i]==scope->peer)matches++;
        }
        return matches==1;
    }
    NSDictionary *current=ownerScopeCapture(scope,moved);
    if(!current)return NO;
    return [scope->baseline isEqual:current] || ownerScopeRejected(scope->source,"changed-nontarget-footprint",0);
}

// Host-side read before WAL and again immediately before submission. The
// worker acquires its own original AX references and repeats the entire proof.
int32_t np_spaces_enrolled_minimized_owner(uint32_t n,int32_t pid,uint64_t generation,uint64_t home,
                                         NPRect frame,uint32_t other,uint64_t parking,NPRect peerFrame) {
    @autoreleasepool {
        if(!n||pid<=1||birth(pid)!=generation||!home||(other==0)!=(parking==0)||other==n||parking==home)return 0;
        NPOriginalOwnerScope *scope=[NPOriginalOwnerScope new];scope->connection=np_stage_connection();
        scope->source=n;scope->pid=pid;scope->generation=generation;scope->home=home;scope->peer=other;scope->parking=parking;
        const double wanted[]={frame.x,frame.y,frame.width,frame.height};
        const double wf[]={peerFrame.x,peerFrame.y,peerFrame.width,peerFrame.height};
        for(int j=0;j<4;j++)if(!isfinite(wanted[j])||(j>=2&&wanted[j]<=0)||
            (other&&(!isfinite(wf[j])||(j>=2&&wf[j]<=0))))return 0;
        memcpy(scope->peerFrame,wf,sizeof(wf));if(scope->connection<=0)return 0;
        id owner=CFBridgingRelease(AXUIElementCreateApplication(pid));AXUIElementRef app=(__bridge AXUIElementRef)owner;
        if(!app||AXUIElementSetMessagingTimeout(app,.10)!=0)return 0;
        CFTypeRef raw=NULL;AXError read=AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&raw);
        id value=CFBridgingRelease(raw);if(read!=0||![value isKindOfClass:NSArray.class]||[value count]!=(other?2u:1u))return 0;
        static AXNumber number;static dispatch_once_t once;dispatch_once(&once,^{number=(AXNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");});
        id source=nil;
        for(id item in value){
            AXUIElementRef e=(__bridge AXUIElementRef)item;CGWindowID idNumber=0;pid_t actual=0;
            if(CFGetTypeID(e)!=AXUIElementGetTypeID()||AXUIElementGetPid(e,&actual)!=0||actual!=pid||
               AXUIElementSetMessagingTimeout(e,.10)!=0||!number||number(e,&idNumber)!=0)return 0;
            if(idNumber==n&&!source)source=item;
            else if(other&&idNumber==other&&!scope->peerAX)scope->peerAX=item;
            else return 0;
        }
        if(!source||(other&&!scope->peerAX))return 0;
        scope->baseline=ownerScopeCapture(scope,NO);
        if(!scope->baseline||!ownerScopeMatches(scope,app,(__bridge AXUIElementRef)source,NO,NO))return 0;
        NPStageWindow row={0};double axFrame[4];uint64_t ids[16];
        if(np_stage_window(n,&row)!=1||row.pid!=pid||row.birth!=generation||row.onboard||!row.layer_zero||
           np_stage_membership(scope->connection,n,ids,16)!=1||ids[0]!=home||np_stage_is_minimized((__bridge void *)source)!=1||
           np_stage_original_ax_frame((__bridge void *)source,axFrame)!=1)return 0;
        for(int j=0;j<4;j++)if(!isfinite(axFrame[j])||!isfinite(row.rect[j])||fabs(axFrame[j]-wanted[j])>1||fabs(row.rect[j]-wanted[j])>1)return 0;
        return birth(pid)==generation&&NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid;
    }
}
