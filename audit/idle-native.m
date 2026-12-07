#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <libproc.h>
#import <sys/proc_info.h>
#import <sys/resource.h>

static id attr(AXUIElementRef e, NSString *key) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)key, &val) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(val);
}
static void printJSON(id value) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingSortedKeys error:nil];
    if (!d) exit(4);
    fwrite(d.bytes, 1, d.length, stdout); putchar('\n');
}
static NSDictionary *nodes(AXUIElementRef app) {
    NSMutableArray *queue = [NSMutableArray arrayWithObject:(__bridge id)app];
    NSMutableSet *visited = [NSMutableSet set];
    NSMutableDictionary *ids = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < queue.count && i < 2000; i++) {
        id item = queue[i];
        if ([visited containsObject:item]) continue;
        [visited addObject:item];
        AXUIElementRef e = (__bridge AXUIElementRef)item;
        NSString *ident = attr(e, @"AXIdentifier");
        if ([ident isKindOfClass:NSString.class] && ident.length && !ids[ident]) ids[ident] = item;
        if (i == 0) {
            NSArray *wins = attr(e, @"AXWindows");
            if ([wins isKindOfClass:NSArray.class]) [queue addObjectsFromArray:wins];
        }
        NSArray *children = attr(e, @"AXChildren");
        if ([children isKindOfClass:NSArray.class]) [queue addObjectsFromArray:children];
    }
    return ids;
}
static NSArray *windows(pid_t pid) {
    NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *w in list) {
        if ([w[(__bridge NSString*)kCGWindowOwnerPID] intValue] != pid) continue;
        [result addObject:@{@"id": w[(__bridge NSString*)kCGWindowNumber] ?: @0,
                            @"bounds": w[(__bridge NSString*)kCGWindowBounds] ?: @{},
                            @"layer": w[(__bridge NSString*)kCGWindowLayer] ?: @0,
                            @"alpha": w[(__bridge NSString*)kCGWindowAlpha] ?: @0}];
    }
    return result;
}
int main(int argc, const char **argv) { @autoreleasepool {
    if (argc < 3) return 2;
    NSString *command = @(argv[1]);
    NSString *wanted = [@(argv[2]) stringByResolvingSymlinksInPath];
    NSBundle *bundle = [NSBundle bundleWithPath:wanted];
    NSRunningApplication *app = nil;
    for (NSRunningApplication *p in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle.bundleIdentifier])
        if ([[p.bundleURL.path stringByResolvingSymlinksInPath] isEqual:wanted]) { app = p; break; }
    if (!app) { printJSON(@{@"pid":@0,@"absent":@YES}); return 0; }
    pid_t pid = app.processIdentifier;
    if ([command isEqual:@"counters"]) {
        struct proc_taskinfo task = {0};
        struct rusage_info_v2 usage = {0};
        int n = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, sizeof(task));
        int err = proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage);
        NSMutableDictionary *v = [@{@"pid":@(pid), @"uptime":@(NSProcessInfo.processInfo.systemUptime)} mutableCopy];
        if (n == sizeof(task)) {
            v[@"threadCount"] = @(task.pti_threadnum);
            v[@"runnableThreads"] = @(task.pti_numrunning);
            v[@"rssBytes"] = @(task.pti_resident_size);
            v[@"contextSwitches"] = @(task.pti_csw);
        }
        if (err == 0) {
            v[@"footprintBytes"] = @(usage.ri_phys_footprint);
            v[@"interruptWakeups"] = @(usage.ri_interrupt_wkups);
            v[@"platformIdleWakeups"] = @(usage.ri_pkg_idle_wkups);
            v[@"diskReadBytes"] = @(usage.ri_diskio_bytesread);
            v[@"diskWriteBytes"] = @(usage.ri_diskio_byteswritten);
        }
        printJSON(v); return 0;
    }
    AXUIElementRef root = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(root, 1.0);
    NSDictionary *tree = AXIsProcessTrusted() ? nodes(root) : @{};
    if ([command isEqual:@"state"]) {
        NSArray *ids = [tree.allKeys sortedArrayUsingSelector:@selector(compare:)];
        printJSON(@{@"pid":@(pid),@"front":NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier ?: @"",
                    @"bundle":app.bundleIdentifier ?: @"", @"isHidden":@(app.hidden),
                    @"sourcePath":wanted,@"windows":windows(pid),@"ids":ids,
                    @"ax":@(AXIsProcessTrusted()),@"uptime":@(NSProcessInfo.processInfo.systemUptime)});
    } else {
        id node = nil;
        if ([command isEqual:@"close"]) {
            id win = tree[@"nearpane-main-window"];
            if (win) node = attr((__bridge AXUIElementRef)win, @"AXCloseButton");
        } else if ([command isEqual:@"press"] && argc == 4) { node = tree[@(argv[3])]; }
        AXError error = node ? AXUIElementPerformAction((__bridge AXUIElementRef)node, kAXPressAction) : kAXErrorNoValue;
        printJSON(@{@"pid":@(pid),@"axResult":@(error),@"controlFound":@(node != nil)});
    }
    CFRelease(root); return 0;
}}
