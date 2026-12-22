// Only compiles into an unsigned command-line unit test. It never enters AppKit
// or the window/Space API. Each test supplies a fresh private directory as the
// journal base.
#define NP_OFFLINE_JOURNAL_TEST 1
#include "../../../../Engine/nearpane-window-engine/src/spaces/platform.m"
const char *np_offline_journal_root;
static NSArray *extraSurfaceFixture;
static NSArray *lookupExtraSurfaces(NSSet *numbers) {
    return [numbers isEqualToSet:[NSSet setWithObjects:@24, @30, nil]] ? extraSurfaceFixture : nil;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 4)
      return 2;
    if (!strncmp(argv[2], "owner-visibility-", 17)) {
      if(!ownerHiddenValue(kAXErrorSuccess,kCFBooleanFalse,NO)||
         !ownerHiddenValue(kAXErrorSuccess,kCFBooleanTrue,YES)||
         ownerHiddenValue(kAXErrorSuccess,kCFBooleanTrue,NO)||
         ownerHiddenValue(kAXErrorNoValue,kCFBooleanFalse,NO)||
         ownerHiddenValue(kAXErrorSuccess,NULL,NO)||
         ownerHiddenValue(kAXErrorSuccess,(__bridge CFTypeRef)@0,NO))return 16;
      uint64_t self=birth(getpid());
      if(!self||originalOwnerProcess(getpid(),self)!=1||originalOwnerProcess(getpid(),self+1)!=0||
         originalOwnerProcess(getpid(),0)!=-1)return 14;
      NSString *nonce=[[[NSUUID alloc] initWithUUIDString:@(argv[3])] UUIDString].lowercaseString;
      NSString *log=[@(argv[1]) stringByAppendingPathComponent:[NSString stringWithFormat:@"spaces-worker-%@.jsonl",nonce]];
      int fd=open(log.fileSystemRepresentation,O_RDWR|O_CREAT|O_NOFOLLOW,0600);
      if(fd<0)return 3;
      NPOwnerVisibilityJournal *j=openVisibilityJournal(fd,nonce,42,101,102);
      if(!j||openVisibilityJournal(fd,NSUUID.UUID.UUIDString.lowercaseString,42,101,102))return 4;
      close(fd);
      NSDictionary *identity=@{@"ticket":@17,@"pid":@42,@"birth":@131,@"window":@81};
      if(!strcmp(argv[2],"owner-visibility-cold")){
        if(visibilityMarkerState(j)!=1||writeVisibilityRecord(j,identity)||removeVisibilityRecord(j,[NSData data],NO))return 5;
        return 0;
      }
      if(visibilityMarkerState(j)!=0||!writeVisibilityRecord(j,identity)||visibilityMarkerState(j)!=1||
         writeVisibilityRecord(j,identity))return 6;
      if(!strcmp(argv[2],"owner-visibility-crash"))_exit(91);
      NSData *original=j->record;
      if(removeVisibilityRecord(j,[@"wrong" dataUsingEncoding:NSUTF8StringEncoding],NO))return 7;
      if(!strcmp(argv[2],"owner-visibility-replaced")){
        if(renameat(j->directory,j->markerName.fileSystemRepresentation,j->directory,"old-marker")!=0)return 8;
        int other=openat(j->directory,j->markerName.fileSystemRepresentation,O_RDWR|O_CREAT|O_EXCL,0600);
        if(other<0)return 9;
        close(other);
        return removeVisibilityRecord(j,original,NO)||visibilityMarkerState(j)!=1?10:0;
      }
      if(!strcmp(argv[2],"owner-visibility-changed")){
        if(pwrite(j->marker,"x",1,0)!=1)return 11;
        return removeVisibilityRecord(j,original,NO)||visibilityMarkerState(j)!=1?12:0;
      }
      if(!sealVisibilityRecord(j,original,17,nonce)||sealVisibilityRecord(j,original,17,nonce))return 15;
      if(!strcmp(argv[2],"owner-visibility-sealed-crash"))_exit(92);
      if(!strcmp(argv[2],"owner-visibility-live-unsent")||!strcmp(argv[2],"owner-visibility-live-sent")){
        // This is the original in-process token and an actual sealed inode.
        // No AppKit object or window is created by the journal unit.
        NPOriginalOwnerReturn *token=[NPOriginalOwnerReturn new];
        token->journal=j;token->bytes=j->record;token->durable=YES;token->mayHaveDispatched=YES;
        void *handle=(__bridge void *)token;
        if(!strcmp(argv[2],"owner-visibility-live-sent")){
          token->hideAttempted=YES;
          return np_stage_abort_unsent_owner_return(handle)==0&&visibilityMarkerState(j)==1?0:16;
        }
        return np_stage_observe_owner_return(handle,1)==5&&np_stage_abort_unsent_owner_return(handle)==1&&
          visibilityMarkerState(j)==0?0:17;
      }
      if(removeVisibilityRecord(j,original,NO)||!removeVisibilityRecord(j,j->record,NO)||visibilityMarkerState(j)!=0)return 13;
      return 0;
    }
    if (!strcmp(argv[2], "owner-release-hid")) {
      NPOriginalOwnerReturn *token=[NPOriginalOwnerReturn new];
      const uint32_t original[5]={1,2,3,4,5},current[5]={2,2,3,5,5};
      memcpy(token->hid,original,sizeof(original));
      token->durable=YES;token->mayHaveDispatched=YES;token->hideAttempted=YES;
      if(ownerObservationInput(token,YES,current)!=token->hid)return 18;
      token->returnFocus=@[@2,@3,@4,@5]; // Only the already retained shape is tested; there is no AX access here.
      if(ownerObservationInput(token,NO,current)!=token->hid||ownerObservationInput(token,YES,current)!=current)return 19;
      token->observedForRelease=YES;memcpy(token->observedHID,current,sizeof(current));
      if(!ownerUnhideInputMatches(token,YES,current)||ownerUnhideInputMatches(token,NO,current))return 20;
      for(unsigned i=0;i<5;i++){
        uint32_t moved[5];memcpy(moved,current,sizeof(moved));moved[i]++;
        if(ownerUnhideInputMatches(token,YES,moved))return 21;
        moved[i]=original[i]-1;
        if(ownerObservationInput(token,YES,moved)!=token->hid)return 22;
      }
      token->externalReturnObserved=YES;
      if(ownerObservationInput(token,YES,current)!=token->hid)return 23;
      token->externalReturnObserved=NO;token->otherReceiverObserved=YES;
      return ownerObservationInput(token,YES,current)==token->hid?0:24;
    }
    if (!strcmp(argv[2], "owner-census")) {
      NPStageOwnerCensus result={0};
      NSSet *ids=[NSSet setWithArray:@[@12,@24]];
      NSDictionary *original=@{(id)kCGWindowNumber:@12,(id)kCGWindowOwnerPID:@100};
      NSDictionary *other=@{(id)kCGWindowNumber:@24,(id)kCGWindowOwnerPID:@200};
      NSDictionary *auxiliary=@{(id)kCGWindowNumber:@24,(id)kCGWindowOwnerPID:@100,(id)kCGWindowLayer:@42};
      if (ownerCensusRows(ids,@[other,original],ids,12,100,&result)!=1 ||
          result.owner_surfaces!=1 || !result.original_present) return 3;
      if (ownerCensusRows(ids,@[original,auxiliary],ids,12,100,&result)!=0 ||
          result.owner_surfaces!=2 || !result.original_present) return 4;
      if (ownerCensusRows(ids,@[original,other],ids,24,100,&result)!=0 || result.original_present) return 5;
      if (ownerCensusRows(ids,@[original,other],[NSSet setWithObject:@12],12,100,&result)!=-3 ||
          ownerCensusRows(ids,@[original],ids,12,100,&result)!=-4 ||
          ownerCensusRows(ids,@[original,original],ids,12,100,&result)!=-5 ||
          ownerCensusRows(ids,@[original,@{(id)kCGWindowNumber:@24}],ids,12,100,&result)!=-5) return 6;
      // Window 24 is present only in AppKit and 30 only in a Space's reverse
      // membership. The original all-window CG list contains only window 12.
      NSSet *base = [NSSet setWithObject:@12], *across = [NSSet setWithObjects:@12, @24, nil];
      NSDictionary *reverse = @{@4: [NSSet setWithObjects:@12, @30, nil]};
      NSDictionary *background = @{(id)kCGWindowNumber:@30, (id)kCGWindowOwnerPID:@100};
      extraSurfaceFixture = @[other, background];
      NSArray *complete = ownerDescriptionUnion(base, @[original], base, across, reverse, 12, 100, lookupExtraSurfaces);
      if (complete.count != 3 || ![complete containsObject:background]) return 7;
      extraSurfaceFixture = @[other];
      if (ownerDescriptionUnion(base, @[original], base, across, reverse, 12, 100, lookupExtraSurfaces)) return 8;
      extraSurfaceFixture = @[other, other];
      if (ownerDescriptionUnion(base, @[original], base, across, reverse, 12, 100, lookupExtraSurfaces)) return 9;
      extraSurfaceFixture = @[@{(id)kCGWindowNumber:@24}, background];
      if (ownerDescriptionUnion(base, @[original], base, across, reverse, 12, 100, lookupExtraSurfaces)) return 10;
      NSSet *closing = [NSSet setWithArray:@[@30,@35]];
      NSDictionary *delta = ownerListDelta(ids, closing, @[original, other, background], 100);
      if (![delta isEqual:@{@"read":@"changed", @"removed":@2, @"added":@2, @"openingOriginalOwner":@2,
                            @"openingOtherOwner":@1, @"absentFromOpeningDescriptions":@1}] ||
          ![ownerListDelta(ids, nil, @[original, other], 100) isEqual:@{@"read":@"unavailable"}]) return 11;
      // A foreign surface disappearing from every view must not change this
      // owner's complete footprint. Both description unions are independent;
      // neither treats an unclassified or undescribed number as foreign.
      NSMutableDictionary *sourceSurface = [original mutableCopy];
      [sourceSurface addEntriesFromDictionary:@{(id)kCGWindowLayer:@0, (id)kCGWindowAlpha:@1,
        (id)kCGWindowBounds:CFBridgingRelease(CGRectCreateDictionaryRepresentation(CGRectMake(10,20,300,200))),
        (id)kCGWindowSharingState:@1, (id)kCGWindowStoreType:@2, (id)kCGWindowIsOnscreen:@YES}];
      NSMutableDictionary *peerSurface = [sourceSurface mutableCopy];
      peerSurface[(id)kCGWindowNumber]=@30; peerSurface[(id)kCGWindowLayer]=@42;
      peerSurface[(id)kCGWindowIsOnscreen]=@NO;
      NSSet *allBefore=[NSSet setWithObjects:@12,@24,@30,nil], *allAfter=[NSSet setWithObjects:@12,@30,nil];
      NSSet *visibleBefore=[NSSet setWithObjects:@12,@24,nil], *visibleAfter=[NSSet setWithObject:@12];
      NSDictionary *reverseBefore=@{@4:visibleBefore,@7:[NSSet setWithObject:@30]};
      NSDictionary *reverseAfter=@{@4:visibleAfter,@7:[NSSet setWithObject:@30]};
      NSArray *beforeRows=ownerDescriptionUnion(allBefore,@[sourceSurface,other,peerSurface],
        visibleBefore,visibleBefore,reverseBefore,12,100,lookupExtraSurfaces);
      NSArray *afterRows=ownerDescriptionUnion(allAfter,@[sourceSurface,peerSurface],
        visibleAfter,visibleAfter,reverseAfter,12,100,lookupExtraSurfaces);
      NPStageOwnerAttachments beforeOwner={0},afterOwner={0};
      beforeOwner.space_count=afterOwner.space_count=2;
      beforeOwner.spaces[0]=afterOwner.spaces[0]=4; beforeOwner.spaces[1]=afterOwner.spaces[1]=7;
      if(!beforeRows||!afterRows||
         !captureOwnerSurfaces(beforeRows,visibleBefore,visibleBefore,100,&beforeOwner)||
         !captureOwnerSurfaces(afterRows,visibleAfter,visibleAfter,100,&afterOwner))return 30;
      for(uint32_t i=0;i<2;i++){
        beforeOwner.surfaces[i].membership_count=afterOwner.surfaces[i].membership_count=1;
        beforeOwner.surfaces[i].membership[0]=afterOwner.surfaces[i].membership[0]=i?7:4;
      }
      if(beforeOwner.surface_count!=2||!sameOwnerAttachments(&beforeOwner,&afterOwner))return 31;
      // Adding the independently identified foreign surface is equally irrelevant.
      if(!sameOwnerAttachments(&afterOwner,&beforeOwner))return 32;
      NPStageOwnerAttachments changedOwner=afterOwner;
      changedOwner.surface_count=1;
      if(sameOwnerAttachments(&beforeOwner,&changedOwner))return 33;
      changedOwner=afterOwner; changedOwner.surfaces[1].number=31;
      if(sameOwnerAttachments(&beforeOwner,&changedOwner))return 34;
      changedOwner=afterOwner; changedOwner.surfaces[1].membership[0]=4;
      if(sameOwnerAttachments(&beforeOwner,&changedOwner))return 35;
      changedOwner=afterOwner; changedOwner.surfaces[1].rect[0]+=1;
      if(sameOwnerAttachments(&beforeOwner,&changedOwner))return 36;
      changedOwner=afterOwner; changedOwner.surfaces[1].visible_across_spaces=1;
      if(sameOwnerAttachments(&beforeOwner,&changedOwner))return 37;
      changedOwner=afterOwner; changedOwner.spaces[1]=8;
      if(sameOwnerAttachments(&beforeOwner,&changedOwner))return 38;
      // Same counts do not prove ownership: a new original-owner auxiliary
      // is retained even when it is on an unrecognized, nonzero layer.
      NSMutableDictionary *newAuxiliary=[peerSurface mutableCopy]; newAuxiliary[(id)kCGWindowNumber]=@24;
      NSArray *newOwnerRows=ownerDescriptionUnion(allBefore,@[sourceSurface,newAuxiliary,peerSurface],
        visibleAfter,visibleAfter,reverseBefore,12,100,lookupExtraSurfaces);
      changedOwner=afterOwner;
      if(!newOwnerRows||!captureOwnerSurfaces(newOwnerRows,visibleAfter,visibleAfter,100,&changedOwner)||
         changedOwner.surface_count!=3||sameOwnerAttachments(&beforeOwner,&changedOwner))return 39;
      if(ownerDescriptionUnion(allBefore,@[sourceSurface,@{(id)kCGWindowNumber:@24},peerSurface],
         visibleAfter,visibleAfter,reverseBefore,12,100,lookupExtraSurfaces))return 40;
      NSMutableDictionary *lostOwner=[sourceSurface mutableCopy];
      lostOwner[(id)kCGWindowOwnerPID]=@200;
      if(ownerDescriptionUnion(allAfter,@[lostOwner,peerSurface],visibleAfter,visibleAfter,
         reverseAfter,12,100,lookupExtraSurfaces))return 41;
      const void *duplicates[] = {(void *)12,(void *)12};
      CFArrayRef raw=CFArrayCreate(NULL,duplicates,2,NULL);
      BOOL rejected=ownerCensusIDs(raw)==nil;
      CFRelease(raw);
      return rejected?0:7;
    }
    if (!strcmp(argv[2], "inventory")) {
      NPStageDesktop managed[] = {{.id=6, .kind=0}, {.id=7, .kind=4}};
      uint64_t valid[] = {7, 8, 6, 7}, ordinary[] = {6, 6, 7}, unknown[] = {6, 7, 8, 8};
      uint64_t triple[] = {6, 7, 7, 7}, missing[] = {6, 8}, zero[] = {0, 6, 7};
      if (!validateInventory(valid, 4, managed, 2) || memcmp(valid, (uint64_t[]){6, 7, 7, 8}, sizeof(valid))) return 3;
      if (validateInventory(ordinary, 3, managed, 2) || validateInventory(unknown, 4, managed, 2) ||
          validateInventory(triple, 4, managed, 2) || validateInventory(missing, 2, managed, 2) ||
          validateInventory(zero, 3, managed, 2)) return 4;
      managed[0] = managed[1];
      return validateInventory(valid, 4, managed, 2) ? 5 : 0;
    }
    np_offline_journal_root = argv[1];
    if (!strcmp(argv[2], "pending"))
      return installedLedgerPrior() == 1 ? 0 : 3;
    NPInstalledFixture *s = [NPInstalledFixture new];
    s->challenge = [[[NSUUID alloc] initWithUUIDString:@(argv[3])] UUIDString]
                       .lowercaseString;
    if (!s->challenge)
      return 2;
    s->panelOnly = !strcmp(argv[2], "panel");
    if (!s->panelOnly) s->subject = (NPInstalledSubject){4242, 101, 100};
    NPStageDesktop top = {
        .display = {1}, .uuid = {2}, .id = 6, .kind = 0, .current = 1};
    double frame[] = {10, 20, 100, 80};
    uint64_t ids[] = {6};
    uint32_t rc = np_stage_fixture_first_journal((__bridge void *)s, &top, 1,
                                                 ids, 1, 6, s->panelOnly ? NULL : frame, 1);
    if (!strcmp(argv[2], "refuse"))
      return rc == 18 ? 0 : 4;
    if (rc != 0)
      return (int)rc;
    // A persist-before-dispatch record with no matching delivery remains
    // unresolved.
    if (np_stage_fixture_journal((__bridge void *)s, 0, 0, 0, 0, 0) != 0)
      return 5;
    if (!strcmp(argv[2], "crash"))
      _exit(91);
    if (!strcmp(argv[2], "retain"))
      return np_stage_fixture_finish_journal((__bridge void *)s, 0);
    if (!strcmp(argv[2], "clean") || s->panelOnly)
      return np_stage_fixture_finish_journal((__bridge void *)s, 1);
    return 2;
  }
}
