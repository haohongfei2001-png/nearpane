#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include "ReadOnlySpaces.h"
#include <unistd.h>
static NSArray<NSNumber *> *descriptions(void) {
    CFArrayRef rows = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!rows) return nil;
    NSArray *owned = CFBridgingRelease(rows); NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *row in owned) { NSNumber *n = row[(id)kCGWindowNumber]; if (![n isKindOfClass:NSNumber.class]) return nil; [ids addObject:n]; }
    return ids;
}
int main(void) { @autoreleasepool {
    int stable = 0, changed = 0, invalid = 0, mismatch = 0;
    for (int sample = 0; sample < 30; sample++) { @autoreleasepool {
        NSArray *before = descriptions(); uint32_t raw[16384]; int count = NPReadOnscreenWindowNumbers(raw, 16384);
        NSMutableArray *current = [NSMutableArray array];
        if (count >= 0 && count <= 16384) for (int i=0;i<count;i++) [current addObject:@(raw[i])];
        NSArray *after = descriptions();
        if (!before || !after || count < 0 || count > 16384) invalid++;
        else if (![before isEqual:after]) changed++;
        else { stable++; if (![before isEqual:current]) mismatch++; }
    } usleep(20000); }
    NSDictionary *receipt = @{ @"samples": @30, @"stable": @(stable), @"changed": @(changed), @"unavailable": @(invalid), @"mismatchedOrderedLists": @(mismatch), @"pass": @(stable >= 10 && mismatch == 0 && invalid == 0), @"scope": @"read-only current user desktop; no focus/window/Space writes; not E2E switch timing" };
    NSData *json = [NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingPrettyPrinted error:nil];
    fwrite(json.bytes, 1, json.length, stdout); fputc('\n',stdout);
    return stable >= 10 && mismatch == 0 && invalid == 0 ? 0 : 1;
} }
