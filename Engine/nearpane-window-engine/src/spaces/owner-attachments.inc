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

static BOOL captureOwnerMembership(int32_t connection, NPStageOwnerAttachments *snapshot) {
    for (uint32_t i = 0; i < snapshot->surface_count; ++i) {
        NPStageOwnerSurface *row = &snapshot->surfaces[i];
        int count = np_stage_membership(connection, row->number, row->membership, NP_STAGE_SURFACE_SPACES);
        if (count < 0) return NO;
        row->membership_count = (uint32_t)count;
        qsort(row->membership, row->membership_count, sizeof(uint64_t), compareIDs);
        for (int k = 0; k < count; ++k) {
            if ((k && row->membership[k - 1] == row->membership[k]) ||
                !bsearch(&row->membership[k], snapshot->spaces, snapshot->space_count, sizeof(uint64_t), compareIDs)) return NO;
        }
    }
    // Read each distinct catalog Space once for the same complete owner set.
    uint64_t members[8192];
    for (uint32_t k = 0; k < snapshot->space_count; ++k) {
        uint64_t space = snapshot->spaces[k];
        if (k && snapshot->spaces[k - 1] == space) continue;
        int count = np_stage_occupants(connection, space, members, 8192);
        if (count < 0) return NO;
        unsigned hits[NP_STAGE_SURFACE_LIMIT] = {0};
        for (int j = 0; j < count; ++j) {
            if (!members[j] || members[j] > UINT32_MAX) return NO;
            NPStageOwnerSurface key = {.number = (uint32_t)members[j]};
            NPStageOwnerSurface *match = bsearch(&key, snapshot->surfaces, snapshot->surface_count,
                                                 sizeof(key), compareSurfaceNumbers);
            if (match) ++hits[match - snapshot->surfaces];
        }
        for (uint32_t i = 0; i < snapshot->surface_count; ++i) {
            NPStageOwnerSurface *row = &snapshot->surfaces[i];
            unsigned expected = bsearch(&space, row->membership, row->membership_count, sizeof(uint64_t), compareIDs) != NULL;
            if (hits[i] != expected) return NO;
        }
    }
    return YES;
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
        NPStageOwnerCensus census = {0};
        if (!onscreen || !across || ownerCensusRows(opening, rows, opening, original, pid, &census) < 0 ||
            !census.original_present || census.owner_surfaces > NP_STAGE_SURFACE_LIMIT) return -3;
        for (NSDictionary *item in rows) {
            if ([item[(id)kCGWindowOwnerPID] intValue] != pid) continue;
            if (!captureSurfaceFacts(item, onscreen, across, &measured.surfaces[measured.surface_count])) return -4;
            ++measured.surface_count;
        }
        qsort(measured.surfaces, measured.surface_count, sizeof(NPStageOwnerSurface), compareSurfaceNumbers);
        if (!captureOwnerMembership(connection, &measured)) return -5;
        uint64_t closing[NP_STAGE_CATALOG_LIMIT];
        if (np_stage_checked_inventory(connection, closing, NP_STAGE_CATALOG_LIMIT) != spaces ||
            memcmp(measured.spaces, closing, spaces * sizeof(uint64_t)) ||
            ![opening isEqualToSet:ownerCGNumbers(kCGWindowListOptionAll)] ||
            ![onscreen isEqualToSet:ownerCGNumbers(kCGWindowListOptionOnScreenOnly)] ||
            ![across isEqualToSet:ownerVisibleAcrossSpaces()] || !same(connection) || birth(pid) != generation) return -6;
        *out = measured;
        return 1;
    } @catch (NSException *e) { return -7; } }
}
