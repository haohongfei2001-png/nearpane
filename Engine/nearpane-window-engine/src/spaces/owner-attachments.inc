// The public AppKit list describes visible windows across all Spaces. It is
// recorded independently of CG onscreen and membership. No titles or contents.
#import <AppKit/AppKit.h>

static NSSet *ownerVisibleAcrossSpaces(void) {
    NSArray *numbers = [NSWindow windowNumbersWithOptions:NSWindowNumberListAllApplications | NSWindowNumberListAllSpaces];
    if (!numbers || numbers.count > 16384) return nil;
    for (NSNumber *item in numbers) {
        uint64_t value = 0;
        if (!exactNumber(item, &value, NO) || value > UINT32_MAX) return nil;
    }
    NSSet *unique = [NSSet setWithArray:numbers];
    return unique.count == numbers.count ? unique : nil;
}

static NSSet *ownerCGNumbers(CGWindowListOption option) {
    CFArrayRef raw = CGWindowListCreate(option, kCGNullWindowID);
    NSSet *numbers = ownerCensusIDs(raw);
    if (raw) CFRelease(raw);
    return numbers;
}

static BOOL captureSurfaceFacts(NSDictionary *row, NSSet *onscreen, NSSet *across, NPStageOwnerSurface *out) {
    NSNumber *number = row[(id)kCGWindowNumber];
    CFTypeRef layer = (__bridge CFTypeRef)row[(id)kCGWindowLayer];
    CFTypeRef alpha = (__bridge CFTypeRef)row[(id)kCGWindowAlpha];
    NSDictionary *bounds = row[(id)kCGWindowBounds];
    CGRect rect = CGRectNull;
    if (!layer || CFGetTypeID(layer) != CFNumberGetTypeID() || CFNumberIsFloatType((CFNumberRef)layer) ||
        !CFNumberGetValue((CFNumberRef)layer, kCFNumberSInt32Type, &out->layer) ||
        !alpha || CFGetTypeID(alpha) != CFNumberGetTypeID() || !CFNumberGetValue((CFNumberRef)alpha, kCFNumberDoubleType, &out->alpha) ||
        !isfinite(out->alpha) || out->alpha < 0 || out->alpha > 1 ||
        ![bounds isKindOfClass:NSDictionary.class] || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &rect) ||
        !isfinite(rect.origin.x) || !isfinite(rect.origin.y) || !isfinite(rect.size.width) || !isfinite(rect.size.height) ||
        rect.size.width < 0 || rect.size.height < 0) return NO;
    uint64_t sharing=0,store=0;
    id rawOnscreen=row[(id)kCGWindowIsOnscreen];
    if(!exactNumber(row[(id)kCGWindowSharingState],&sharing,YES)||sharing>UINT32_MAX||
       !exactNumber(row[(id)kCGWindowStoreType],&store,YES)||store>UINT32_MAX||
       (rawOnscreen&&CFGetTypeID((__bridge CFTypeRef)rawOnscreen)!=CFBooleanGetTypeID()))return NO;
    out->sharing=(uint32_t)sharing;out->store=(uint32_t)store;
    out->onscreen_attribute=rawOnscreen?([rawOnscreen boolValue]?2:1):0;
    out->number = number.unsignedIntValue;
    out->rect[0] = rect.origin.x; out->rect[1] = rect.origin.y;
    out->rect[2] = rect.size.width; out->rect[3] = rect.size.height;
    out->onscreen = [onscreen containsObject:number];
    out->visible_across_spaces = [across containsObject:number];
    id flag = row[(id)kCGWindowIsOnscreen];
    return !flag || (CFGetTypeID((__bridge CFTypeRef)flag) == CFBooleanGetTypeID() && [flag boolValue] == out->onscreen);
}

static int compareSurfaceNumbers(const void *a, const void *b) {
    uint32_t left = ((const NPStageOwnerSurface *)a)->number, right = ((const NPStageOwnerSurface *)b)->number;
    return (left > right) - (left < right);
}

// A background window can have real membership or an AppKit window number
// while missing from CG's all-window list. A complete census must resolve the
// owner of every such number, including those outside the enrolled process.
static NSDictionary<NSNumber *, NSSet *> *ownerSpaceMembers(int32_t connection, const NPStageOwnerAttachments *scope) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    uint64_t members[8192];
    for (uint32_t i = 0; i < scope->space_count; ++i) {
        NSNumber *space = @(scope->spaces[i]);
        if (result[space]) continue; // The original inventory retains both fullscreen occurrences.
        int count = np_stage_occupants(connection, space.unsignedLongLongValue, members, 8192);
        if (count < 0) return nil;
        NSMutableSet *numbers = [NSMutableSet setWithCapacity:(NSUInteger)count];
        for (int j = 0; j < count; ++j) {
            if (!members[j] || members[j] > UINT32_MAX) return nil;
            [numbers addObject:@(members[j])];
        }
        if (numbers.count != (NSUInteger)count) return nil;
        result[space] = numbers;
    }
    return result;
}

static NSArray *supplementalOwnerRows(NSSet *missing) {
    CFMutableArrayRef query = CFArrayCreateMutable(NULL, missing.count, NULL);
    if (!query) return nil;
    for (NSNumber *number in missing) CFArrayAppendValue(query, (const void *)(uintptr_t)number.unsignedIntValue);
    NSArray *extra = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(query));
    CFRelease(query);
    return extra;
}

static NSArray *ownerDescriptionUnion(NSSet *opening, NSArray *rows, NSSet *onscreen, NSSet *across,
                                      NSDictionary<NSNumber *, NSSet *> *members, uint32_t original, int32_t pid,
                                      NSArray *(*supplement)(NSSet *)) {
    NPStageOwnerCensus base = {0};
    if (ownerCensusRows(opening, rows, opening, original, pid, &base) < 0) return nil;
    NSMutableSet *universe = [opening mutableCopy];
    [universe unionSet:across]; [universe unionSet:onscreen];
    for (NSSet *numbers in members.allValues) {
        [universe unionSet:numbers];
        if (universe.count > 16384) return nil;
    }
    NSMutableSet *missing = [universe mutableCopy];
    [missing minusSet:opening];
    NSArray *complete = rows;
    if (missing.count) {
        NSArray *extra = supplement(missing);
        if (extra.count != missing.count) return nil;
        complete = [rows arrayByAddingObjectsFromArray:extra];
    }
    NPStageOwnerCensus census = {0};
    if (ownerCensusRows(universe, complete, universe, original, pid, &census) < 0 ||
        !census.original_present || census.owner_surfaces > NP_STAGE_SURFACE_LIMIT) return nil;
    return complete;
}

static BOOL captureOwnerMembership(int32_t connection, NPStageOwnerAttachments *snapshot,
                                   NSDictionary<NSNumber *, NSSet *> *reverse) {
    for (uint32_t i = 0; i < snapshot->surface_count; ++i) {
        NPStageOwnerSurface *row = &snapshot->surfaces[i];
        int count = np_stage_membership(connection, row->number, row->membership, NP_STAGE_SURFACE_SPACES);
        if (count < 0) return NO;
        row->membership_count = (uint32_t)count;
        qsort(row->membership, row->membership_count, sizeof(uint64_t), compareIDs);
        for (int k = 0; k < count; ++k) {
            if ((k && row->membership[k - 1] == row->membership[k]) ||
                !reverse[@(row->membership[k])]) return NO;
        }
        for (NSNumber *space in reverse) {
            uint64_t id = space.unsignedLongLongValue;
            BOOL forwardHit = bsearch(&id, row->membership, row->membership_count, sizeof(id), compareIDs) != NULL;
            if ([reverse[space] containsObject:@(row->number)] != forwardHit) return NO;
        }
    }
    return YES;
}

// Every row has already passed the complete cross-source description union.
// Keep every surface of the original owner, including unclassified auxiliaries.
static BOOL captureOwnerSurfaces(NSArray *rows, NSSet *onscreen, NSSet *across,
                                 int32_t pid, NPStageOwnerAttachments *out) {
    out->surface_count = 0;
    for (NSDictionary *item in rows) {
        if ([item[(id)kCGWindowOwnerPID] intValue] != pid) continue;
        if (out->surface_count >= NP_STAGE_SURFACE_LIMIT ||
            !captureSurfaceFacts(item, onscreen, across, &out->surfaces[out->surface_count])) return NO;
        ++out->surface_count;
    }
    qsort(out->surfaces, out->surface_count, sizeof(NPStageOwnerSurface), compareSurfaceNumbers);
    return out->surface_count > 0;
}

static BOOL sameOwnerAttachments(const NPStageOwnerAttachments *a, const NPStageOwnerAttachments *b) {
    if (!a || !b || a->space_count != b->space_count || a->space_count > NP_STAGE_CATALOG_LIMIT ||
        a->surface_count != b->surface_count || a->surface_count > NP_STAGE_SURFACE_LIMIT ||
        memcmp(a->spaces, b->spaces, a->space_count * sizeof(uint64_t))) return NO;
    for (uint32_t i = 0; i < a->surface_count; ++i) {
        const NPStageOwnerSurface *x = &a->surfaces[i], *y = &b->surfaces[i];
        if (x->number != y->number || x->onscreen != y->onscreen ||
            x->visible_across_spaces != y->visible_across_spaces || x->sharing != y->sharing ||
            x->store != y->store || x->onscreen_attribute != y->onscreen_attribute ||
            x->layer != y->layer || x->alpha != y->alpha ||
            x->membership_count != y->membership_count || x->membership_count > NP_STAGE_SURFACE_SPACES ||
            memcmp(x->membership, y->membership, x->membership_count * sizeof(uint64_t))) return NO;
        for (int j = 0; j < 4; ++j) if (x->rect[j] != y->rect[j]) return NO;
    }
    return YES;
}

// Only count changed IDs. A new or otherwise undescribed number has unknown
// ownership. Never infer that it belongs to a foreign process.
static NSDictionary *ownerListDelta(NSSet *before, NSSet *after, NSArray *openingRows, int32_t pid) {
    if (!after) return @{@"read": @"unavailable"};
    NSMutableSet *changed = [before mutableCopy], *added = [after mutableCopy];
    [changed minusSet:after];
    [added minusSet:before];
    NSUInteger removed = changed.count;
    [changed unionSet:added];
    NSUInteger originalOwner = 0, otherOwner = 0;
    for (NSDictionary *row in openingRows) {
        NSNumber *number = row[(id)kCGWindowNumber];
        if (![changed containsObject:number]) continue;
        if ([row[(id)kCGWindowOwnerPID] intValue] == pid) ++originalOwner;
        else ++otherOwner;
    }
    return @{@"read": @"changed", @"removed": @(removed), @"added": @(added.count),
             @"openingOriginalOwner": @(originalOwner), @"openingOtherOwner": @(otherOwner),
             @"absentFromOpeningDescriptions": @(changed.count - originalOwner - otherOwner)};
}

int32_t np_stage_owner_attachments(int32_t connection, uint32_t original, int32_t pid,
                                   uint64_t generation, NPStageOwnerAttachments *out) {
    if (!out) return -1;
    memset(out, 0, sizeof(*out));
    @autoreleasepool { @try {
        if (!original || pid <= 1 || !generation || !same(connection) || birth(pid) != generation) return -1;
        NPStageOwnerAttachments measured = {0};
        int spaces = np_stage_checked_inventory(connection, measured.spaces, NP_STAGE_CATALOG_LIMIT);
        if (spaces <= 0) return -2;
        measured.space_count = (uint32_t)spaces;
        CFArrayRef raw = CGWindowListCreate(kCGWindowListOptionAll, kCGNullWindowID);
        NSSet *opening = ownerCensusIDs(raw);
        NSArray *rows = opening ? CFBridgingRelease(CGWindowListCreateDescriptionFromArray(raw)) : nil;
        if (raw) CFRelease(raw);
        NSSet *onscreen = ownerCGNumbers(kCGWindowListOptionOnScreenOnly);
        NSSet *across = ownerVisibleAcrossSpaces();
        NSDictionary *reverse = ownerSpaceMembers(connection, &measured);
        if (!opening || !onscreen || !across || !reverse) return -3;
        NSArray *allRows = ownerDescriptionUnion(opening, rows, onscreen, across, reverse, original, pid, supplementalOwnerRows);
        if (!allRows) return -8;
        if (!captureOwnerSurfaces(allRows, onscreen, across, pid, &measured)) return -4;
        if (!captureOwnerMembership(connection, &measured, reverse)) return -5;

        // Another process may open or close a surface while this owner is
        // sampled. Resolve the closing universe independently; missing rows,
        // unknown owners and new original-owner auxiliaries still cannot pass.
        NPStageOwnerAttachments observed = {0};
        observed.space_count = measured.space_count;
        memcpy(observed.spaces, measured.spaces, spaces * sizeof(uint64_t));
        CFArrayRef closingRaw = CGWindowListCreate(kCGWindowListOptionAll, kCGNullWindowID);
        NSSet *closingIDs = ownerCensusIDs(closingRaw);
        NSArray *closingRows = closingIDs ? CFBridgingRelease(CGWindowListCreateDescriptionFromArray(closingRaw)) : nil;
        if (closingRaw) CFRelease(closingRaw);
        NSSet *closingOnscreen = ownerCGNumbers(kCGWindowListOptionOnScreenOnly);
        NSSet *closingAcross = ownerVisibleAcrossSpaces();
        NSDictionary *closingReverse = ownerSpaceMembers(connection, &observed);
        if (!closingIDs || !closingOnscreen || !closingAcross || !closingReverse) return -3;
        NSArray *closingAllRows = ownerDescriptionUnion(closingIDs, closingRows, closingOnscreen,
            closingAcross, closingReverse, original, pid, supplementalOwnerRows);
        if (!closingAllRows) return -8;
        if (!captureOwnerSurfaces(closingAllRows, closingOnscreen, closingAcross, pid, &observed)) return -4;
        if (!captureOwnerMembership(connection, &observed, closingReverse)) return -5;
        uint64_t closing[NP_STAGE_CATALOG_LIMIT];
        int closingCount = np_stage_checked_inventory(connection, closing, NP_STAGE_CATALOG_LIMIT);
        if (closingCount <= 0 || closingCount != spaces || memcmp(measured.spaces, closing, spaces * sizeof(uint64_t))) {
            if (getenv("NP_SPACES_LAUNCH_TRACE"))
                fprintf(stderr,"{\"event\":\"spacesOwnerCensusClose\",\"window\":%u,\"phase\":\"managed-inventory\","
                    "\"openingCount\":%d,\"closingCount\":%d}\n",original,spaces,closingCount);
            return -6;
        }
        NSString *phase = nil;
        NSNumber *changedSpace = nil;
        NSSet *before = nil, *after = nil;
        if (![reverse isEqualToDictionary:closingReverse]) {
            phase = @"reverse-membership";
            for (NSNumber *space in reverse) {
                if (![reverse[space] isEqualToSet:closingReverse[space]]) {
                    changedSpace = space;
                    before = reverse[space];
                    after = closingReverse[space];
                    break;
                }
            }
        } else if (![opening isEqualToSet:(after = closingIDs)]) {
            before = opening; phase = @"cg-all";
        } else if (![onscreen isEqualToSet:(after = closingOnscreen)]) {
            before = onscreen; phase = @"cg-onscreen";
        } else if (![across isEqualToSet:(after = closingAcross)]) {
            before = across; phase = @"appkit-across-spaces";
        }
        BOOL connectionMatches = same(connection);
        uint64_t closingBirth = birth(pid);
        BOOL ownerUnchanged = sameOwnerAttachments(&measured, &observed);
        if (!ownerUnchanged || !connectionMatches || closingBirth != generation) {
            if (getenv("NP_SPACES_LAUNCH_TRACE")) {
                NSDictionary *diagnostic = @{@"event": @"spacesOwnerCensusClose", @"window": @(original),
                    @"phase": phase ?: (ownerUnchanged ? @"owner-or-connection" : @"owner-footprint"),
                    @"ownerUnchanged": @(ownerUnchanged), @"space": changedSpace ?: NSNull.null,
                    @"pid": @(pid), @"birth": @(generation), @"closingBirth": @(closingBirth),
                    @"connectionMatches": @(connectionMatches),
                    @"delta": phase ? ownerListDelta(before, after, allRows, pid) : NSNull.null};
                NSData *json = [NSJSONSerialization dataWithJSONObject:diagnostic options:0 error:NULL];
                if (json) fprintf(stderr, "%.*s\n", (int)json.length, (const char *)json.bytes);
            }
            return -6;
        }
        *out = observed;
        return 1;
    } @catch (NSException *e) { return -7; } }
}

// Pre-WAL read used by the Host and rechecked by the original worker.  The
// native owner must have exactly one materialized surface across all sources.
int32_t np_spaces_single_minimized_owner(uint32_t number,int32_t pid,uint64_t started,uint64_t home) {
    int32_t connection=np_stage_connection();
    NPStageOwnerAttachments scope={0};
    if(!home||connection<=0||np_stage_owner_attachments(connection,number,pid,started,&scope)!=1||
       scope.surface_count!=1)return 0;
    const NPStageOwnerSurface *only=&scope.surfaces[0];
    return only->number==number&&!only->onscreen&&only->layer==0&&
        only->membership_count==1&&only->membership[0]==home;
}
