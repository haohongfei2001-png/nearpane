// Observe the short-lived Cancel Check or Cancel Download button in the
// verified predecessor's own window. Never treat Later or Install on Quit
// as cancellation. No preferences, prompts or platform settings are touched.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static id value(AXUIElementRef item, CFStringRef attr) {
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(item, attr, &v) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(v);
}

static NSString *titleOf(AXUIElementRef item) {
    NSString *title = value(item, kAXTitleAttribute);
    return title.length ? title : value(item, kAXDescriptionAttribute);
}

static NSDictionary *buttons(AXUIElementRef root) {
    NSMutableArray *pending = [NSMutableArray arrayWithArray:value(root, kAXWindowsAttribute) ?: @[]];
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    NSMutableSet *visited = [NSMutableSet set];
    while (pending.count && visited.count < 1600) {
        id object = pending.lastObject;
        [pending removeLastObject];
        if ([visited containsObject:object]) continue;
        [visited addObject:object];
        AXUIElementRef item = (__bridge AXUIElementRef)object;
        NSString *identifier = value(item, kAXIdentifierAttribute);
        if ([identifier hasPrefix:@"np.update."] && [value(item, kAXRoleAttribute) isEqual:@"AXButton"] &&
            [value(item, kAXEnabledAttribute) boolValue]) {
            // SwiftUI may expose the parent's identifier on all children.
            // Keep links out, and never choose between duplicate button titles.
            NSString *title = titleOf(item);
            if (title.length) found[title] = found[title] ? NSNull.null : object;
        }
        NSArray *children = value(item, kAXChildrenAttribute);
        if ([children isKindOfClass:NSArray.class]) [pending addObjectsFromArray:children];
    }
    return found;
}

static BOOL press(NSDictionary *controls, NSString *title, NSString *identifier, NSMutableArray *events) {
    id object = controls[title];
    if (!object || object == NSNull.null) return NO;
    AXUIElementRef node = (__bridge AXUIElementRef)object;
    NSString *label = titleOf(node);
    NSString *actual = value(node, kAXIdentifierAttribute);
    BOOL inherited = [actual isEqual:@"np.update.embedded"] &&
        ([identifier isEqual:@"np.update.primary"] || [identifier isEqual:@"np.update.secondary"]);
    if (!([actual isEqual:identifier] || inherited) || ![label isEqual:title] ||
        ![value(node,kAXRoleAttribute) isEqual:@"AXButton"] ||
        ![value(node,kAXEnabledAttribute) boolValue]) return NO;
    AXError result = AXUIElementPerformAction(node, kAXPressAction);
    [events addObject:@{@"id":actual, @"label":label, @"axResult":@(result),
                        @"at":@([[NSDate date] timeIntervalSince1970])}];
    return result == kAXErrorSuccess;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 4 || !AXIsProcessTrusted()) return 2;
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (![env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"] ||
        ![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]) return 2;
    pid_t pid = atoi(argv[1]);
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *path = [@(argv[2]) stringByResolvingSymlinksInPath];
    if (![app.bundleURL.path.stringByResolvingSymlinksInPath isEqual:path] ||
        ![app.bundleIdentifier isEqual:@"com.holdsnow.nearpane.alpha"]) return 3;
    AXUIElementRef root = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(root, 0.8);
    NSMutableArray *events = [NSMutableArray array];
    NSString *request = @(argv[3]);
    BOOL downloadOnly = [request isEqual:@"cancel-download"];
    BOOL cancelling = downloadOnly || [request isEqual:@"cancel"];
    NSDictionary *allowed = @{@"下载更新":@"np.update.primary", @"继续安装…":@"np.update.primary",
                              @"知道了":@"np.update.primary", @"退出时安装":@"np.update.secondary"};
    BOOL checked = NO, downloaded = NO, dispatched = NO;
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    NSDictionary *observed = @{};
    while (!app.terminated && NSProcessInfo.processInfo.systemUptime - start < (cancelling ? 35 : 3)) {
        @autoreleasepool {
            NSDictionary *controls = buttons(root);
            observed = controls;
            if (!cancelling) {
                if (allowed[request]) dispatched = press(controls, request, allowed[request], events);
                break;
            }
            if (controls[@"安装并重新打开"]) break;
            NSUInteger count = events.count;
            NSString *title = downloadOnly ? @"取消下载" : @"取消检查";
            if (checked && controls[title] && (!downloadOnly || downloaded)) {
                dispatched = press(controls, title, @"np.update.secondary", events);
                if (dispatched || events.count != count) break;
            } else if (!checked && (controls[@"检查更新…"] || controls[@"查看更新…"])) {
                NSString *title = controls[@"检查更新…"] ? @"检查更新…" : @"查看更新…";
                checked = press(controls, title, @"np.update.check", events);
                if (!checked) break;
                continue;
            } else if (downloadOnly && checked && !downloaded && controls[@"下载更新"]) {
                downloaded = press(controls, @"下载更新", @"np.update.primary", events);
                if (!downloaded) break;
                continue;
            }
            [NSThread sleepForTimeInterval:0.012];
        }
    }
    CFRelease(root);
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"pid":@(pid),@"events":events,
                        @"lastButtons":observed.allKeys,@"dispatched":@(dispatched)} options:0 error:NULL];
    if (data) fwrite(data.bytes,1,data.length,stdout);
    return dispatched ? 0 : 4;
}}
