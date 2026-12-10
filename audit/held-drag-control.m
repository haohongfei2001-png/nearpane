// Reuse the existing identity checks, AX observations and HID functions.
// clang -fobjc-arc -framework Cocoa -framework ApplicationServices -framework Carbon held-drag-control.m -o held-drag-control
// The ordinary native-control requests also work. "heldDrag" adds only a bounded
// hold for a new held-refresh-N.json receipt from held-drag-refresh.swift.
#define main nearpaneOriginalControlMain
#include "native-control.m"
#undef main

static NSDictionary *waitForReceipt(NSString *path, NSRunningApplication *app) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 12;
    while (!app.terminated && NSProcessInfo.processInfo.systemUptime < deadline) {
        NSData *received = [NSData dataWithContentsOfFile:path];
        if (received) {
            id json = [NSJSONSerialization JSONObjectWithData:received options:0 error:nil];
            if ([json isKindOfClass:NSDictionary.class]) return json;
        }
        usleep(30000);
    }
    return nil;
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc != 2) return 2;
    NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
    NSDictionary *request = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![request isKindOfClass:NSDictionary.class]) return 2;
    if (![request[@"operation"] isEqual:@"heldDrag"]) return nearpaneOriginalControlMain(argc, argv);
    NSString *marker = request[@"refreshReceipt"];
    if (![marker hasPrefix:@"/"] || [NSFileManager.defaultManager fileExistsAtPath:marker]) return 2;
    NSString *pressedMarker = nil;
    if ([request[@"preSession"] boolValue]) {
        if (![marker.lastPathComponent hasPrefix:@"held-refresh-"]) return 2;
        NSString *name = [marker.lastPathComponent stringByReplacingOccurrencesOfString:@"held-refresh-" withString:@"pressed-refresh-"];
        pressedMarker = [marker.stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
        if ([NSFileManager.defaultManager fileExistsAtPath:pressedMarker]) return 2;
    }
    pid_t pid = [request[@"pid"] intValue];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *expected = [request[@"bundlePath"] stringByResolvingSymlinksInPath];
    if (!app || !expected.length || ![[app.bundleURL.path stringByResolvingSymlinksInPath] isEqual:expected]) return 3;
    AXUIElementRef root = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(root, 2);
    rows = [NSMutableArray new]; matches = [NSMutableArray new]; wanted = request[@"identifier"];
    for (id window in children(root, kAXWindowsAttribute)) walk((__bridge AXUIElementRef)window, 0);
    CFRelease(root);
    if (matches.count != 1) { emit(@{@"error":@"Expected one source", @"matches":@(matches.count)}); return 5; }
    AXUIElementRef target = (__bridge AXUIElementRef)matches.firstObject;
    CGRect box; if (!rect(target, &box) || box.size.width <= 0 || box.size.height <= 0) return 7;
    CGPoint start = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
    NSArray *origin = request[@"start"];
    if (origin.count != 2) return 7;
    start = CGPointMake([origin[0] doubleValue], [origin[1] doubleValue]);
    if (!isfinite(start.x) || !isfinite(start.y) || !CGRectContainsPoint(box,start)) return 7;
    NSArray *destination = request[@"destination"];
    if (destination.count != 2 || !hits(target, start)) return 8;
    CGPoint end = CGPointMake([destination[0] doubleValue], [destination[1] doubleValue]);
    if (!isfinite(end.x) || !isfinite(end.y) || hitPID(end) != [request[@"destinationPID"] intValue]) return 8;
    BOOL held = NO, refreshed = NO, cancelled = [request[@"cancel"] boolValue];
    NSDictionary *receipt = nil, *pressed = nil;
    NSInteger beforePasteboard = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag].changeCount;
    @try {
        mouse(kCGEventMouseMoved, start, 0); usleep(90000);
        mouse(kCGEventLeftMouseDown, start, 0); held = YES; usleep(140000);
        if (pressedMarker) {
            pressed = waitForReceipt(pressedMarker, app);
            NSString *source = [@"held-drag-source-" stringByAppendingString:pressed[@"sourceAssetID"] ?: @""];
            if (![source isEqual:wanted] || ![pressed[@"samePress"] boolValue] || ![pressed[@"buttonDown"] boolValue]
                || ![pressed[@"pasteboardUnchanged"] boolValue] || ![pressed[@"addedRecordInProjection"] boolValue]
                || ![pressed[@"addedRecordInNativeCollection"] boolValue]
                || [pressed[@"rowsAfter"] integerValue] != [pressed[@"rowsBefore"] integerValue] + 1
                || [NSPasteboard pasteboardWithName:NSPasteboardNameDrag].changeCount != beforePasteboard
                || hitPID(end) != [request[@"destinationPID"] intValue] || app.terminated) {
                emit(@{@"error":@"Refresh before drag was not witnessed", @"pressedReceipt":pressed ?: @{}});
                return 9; // The finally block releases outside the source cell.
            }
        }
        for (int step = 1; step <= 24; step++) {
            double t = step / 24.0;
            mouse(kCGEventLeftMouseDragged, CGPointMake(start.x + (end.x-start.x)*t, start.y + (end.y-start.y)*t), 0);
            usleep(30000);
        }
        receipt = waitForReceipt(marker, app);
        refreshed = [receipt[@"nativeSourceActive"] boolValue] && [receipt[@"refreshWhileButtonDown"] boolValue]
            && [receipt[@"dragPasteboardMatchesOriginal"] boolValue] && [receipt[@"addedRecordInProjection"] boolValue]
            && [receipt[@"addedRecordInNativeCollection"] boolValue]
            && (!pressedMarker || [pressed[@"sourceAssetID"] isEqual:receipt[@"sourceAssetID"]])
            && [receipt[@"rowsAfter"] integerValue] == [receipt[@"rowsBefore"] integerValue] + 1;
        if (cancelled || !refreshed) key(pid, kVK_Escape, 0, nil);
    } @finally {
        // A failed observer cannot leave the user's pointer held.
        if (held) mouse(kCGEventLeftMouseUp, end, 0);
    }
    emit(@{@"inputPosted":@YES, @"sourceProcessAlive":@(!app.terminated), @"refreshObservedWhileHeld":@(refreshed),
        @"pressedReceipt":pressed ?: @{},
        @"cancelRequested":@(cancelled || !refreshed), @"receipt":receipt ?: @{},
        @"dragPasteboardChanged":@([NSPasteboard pasteboardWithName:NSPasteboardNameDrag].changeCount != beforePasteboard)});
    return refreshed && !app.terminated ? 0 : 9;
} }
